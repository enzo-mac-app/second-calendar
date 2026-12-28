import CoreGraphics
import Metal
import MetalPerformanceShaders
import simd

/// Draws calendar pages in mid-air (PageCurl) with their shading and soft shadow, on a clear background.
/// The shaders are compiled from source at run time, so building the app doesn't need Xcode's separate Metal toolchain.
/// Made on a background thread, then only used on the main one.
final class PageFlipRenderer: @unchecked Sendable {
    /// Nil until `prepare` is done, and on a Mac without Metal; pages then change without turning.
    @MainActor private(set) static var shared: PageFlipRenderer?

    /// Compiling the shaders takes a moment, so it is done before the first page is turned.
    static func prepare() {
        DispatchQueue.global(qos: .userInitiated).async {
            let made = PageFlipRenderer()
            DispatchQueue.main.async { if shared == nil { shared = made } }
        }
    }

    struct Sheet {
        /// The printed side, including the parts of the rings that lie over it.
        let page: MTLTexture
        let curl: PageCurl
    }

    /// The colours of the paper, which differ between light and dark.
    struct Paper {
        var back: SIMD3<Float>
        /// How much darker the sheet gets where it bends away.
        var shading: Float
        var shadow: Float
        static let light = Paper(back: SIMD3(0.985, 0.985, 0.98), shading: 0.2, shadow: 0.2)
        static let dark = Paper(back: SIMD3(0.235, 0.235, 0.25), shading: 0.42, shadow: 0.5)
    }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    private static let samples = 4
    private static let columns = 14, rows = 96
    /// As many pages as can be in the air at once.
    static let most = 6
    /// Shadows are kept with the height of the paper that casts them.
    private static let shadowFormat = MTLPixelFormat.rg16Float

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let sheetPipeline: MTLRenderPipelineState
    private let maskPipeline: MTLRenderPipelineState
    private let shadowPipeline: MTLRenderPipelineState
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private let sampler: MTLSamplerState
    private let blur: MPSImageGaussianBlur
    private let indices: MTLBuffer
    private let indexCount: Int
    private var colorTexture: MTLTexture?
    private var depthTexture: MTLTexture?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaders, options: nil) else { return nil }
        self.device = device
        self.queue = queue

        func pipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat, samples: Int, depth: Bool,
                      blend: (MTLRenderPipelineColorAttachmentDescriptor) -> Void) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.rasterSampleCount = samples
            d.colorAttachments[0].pixelFormat = format
            d.colorAttachments[0].isBlendingEnabled = true
            blend(d.colorAttachments[0])
            if depth { d.depthAttachmentPixelFormat = .depth32Float }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        // Everything is premultiplied: new + old × (1 − new alpha).
        func over(_ a: MTLRenderPipelineColorAttachmentDescriptor) {
            a.sourceRGBBlendFactor = .one
            a.sourceAlphaBlendFactor = .one
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        // The sheet covers itself where it folds over; its shadow must not count twice.
        func darkest(_ a: MTLRenderPipelineColorAttachmentDescriptor) {
            a.rgbBlendOperation = .max
            a.alphaBlendOperation = .max
        }
        guard let sheet = pipeline("sheetVertex", "sheetFragment", format: Self.pixelFormat, samples: Self.samples, depth: true, blend: over),
              let mask = pipeline("maskVertex", "maskFragment", format: Self.shadowFormat, samples: 1, depth: false, blend: darkest),
              let shadow = pipeline("shadowVertex", "shadowFragment", format: Self.pixelFormat, samples: Self.samples, depth: true, blend: over)
        else { return nil }
        sheetPipeline = sheet
        maskPipeline = mask
        shadowPipeline = shadow

        func depthState(_ on: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = on ? .lessEqual : .always
            d.isDepthWriteEnabled = on
            return device.makeDepthStencilState(descriptor: d)
        }
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.mipFilter = .linear
        s.maxAnisotropy = 8              // the page is seen almost edge-on where it bends
        guard let on = depthState(true), let off = depthState(false), let sampler = device.makeSamplerState(descriptor: s) else { return nil }
        depthOn = on
        depthOff = off
        self.sampler = sampler
        blur = MPSImageGaussianBlur(device: device, sigma: 9)
        blur.edgeMode = .clamp

        var list: [UInt16] = []
        let across = UInt16(Self.columns + 1)
        for r in 0..<UInt16(Self.rows) {
            for c in 0..<UInt16(Self.columns) {
                let i = r * across + c
                list += [i, i + 1, i + across, i + 1, i + across + 1, i + across]
            }
        }
        indexCount = list.count
        guard let indices = device.makeBuffer(bytes: list, length: list.count * 2) else { return nil }
        self.indices = indices
    }

    /// A page picture as a texture, with smaller copies for the parts seen edge-on.
    func texture(from image: CGImage) -> MTLTexture? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        guard let data = context.data, let texture = device.makeTexture(descriptor: d) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        if let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            commands.commit()
        }
        return texture
    }

    /// Draws `sheets`, the lowest first, into `target`. `origin` is where the pages' top left corner is in a view
    /// of `viewSize` points.
    func draw(_ sheets: [Sheet], origin: CGPoint, viewSize: CGSize, paper: Paper, into target: MTLTexture, commands: MTLCommandBuffer) {
        guard let targets = multisampled(width: target.width, height: target.height) else { return }

        let scale = Float(target.width) / Float(viewSize.width)
        var prepared: [(sheet: Sheet, vertices: MTLBuffer, uniforms: Uniforms)] = []
        var shadows: [MTLTexture] = []
        for sheet in sheets.suffix(Self.most) {
            let vertices = mesh(sheet.curl)
            guard let buffer = device.makeBuffer(bytes: vertices, length: MemoryLayout<Vertex>.stride * vertices.count) else { continue }
            var uniforms = Uniforms(sheet.curl, origin: origin, viewSize: viewSize, scale: scale, paper: paper, layer: Int32(prepared.count))
            guard let shadow = shadowMask(buffer, &uniforms, viewSize: viewSize, commands: commands) else { continue }
            prepared.append((sheet, buffer, uniforms))
            shadows.append(shadow)
        }
        for i in prepared.indices { prepared[i].uniforms.count = Int32(prepared.count) }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.color
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = targets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if var uniforms = prepared.first?.uniforms, let any = shadows.first {
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.setFragmentTextures(shadows + Array(repeating: any, count: Self.most - shadows.count), range: 1..<(1 + Self.most))
            // First what falls on the calendar; the sheets then look up for themselves what falls on them.
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setRenderPipelineState(shadowPipeline)
            encoder.setDepthStencilState(depthOff)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.setRenderPipelineState(sheetPipeline)
        encoder.setDepthStencilState(depthOn)
        for item in prepared {
            var uniforms = item.uniforms
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setVertexBuffer(item.vertices, offset: 0, index: 0)
            encoder.setFragmentTexture(item.sheet.page, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0)
        }
        encoder.endEncoding()
    }

    // MARK: Pieces

    private struct Vertex {
        var x, y, z: Float
        var angle: Float
        var u, v: Float
    }

    private struct Uniforms {
        var viewSize: SIMD2<Float>
        var origin: SIMD2<Float>
        var pageSize: SIMD2<Float>
        var viewDistance: Float
        var radius: Float
        var back: SIMD4<Float>
        var shading: Float
        var shadow: Float
        /// Pixels per point.
        var scale: Float
        /// Which sheet this is, of `count`. Later ones lie on top of earlier ones where both are flat.
        var layer: Int32
        var count: Int32 = 0
        var unused: (Int32, Int32, Int32) = (0, 0, 0)

        init(_ curl: PageCurl, origin: CGPoint, viewSize: CGSize, scale: Float, paper: Paper, layer: Int32) {
            self.viewSize = SIMD2(Float(viewSize.width), Float(viewSize.height))
            self.origin = SIMD2(Float(origin.x), Float(origin.y))
            pageSize = SIMD2(Float(curl.size.width), Float(curl.size.height))
            viewDistance = Float(PageCurl.viewDistance(curl.size))
            radius = Float(curl.radius)
            back = SIMD4(paper.back, 1)
            shading = paper.shading
            shadow = paper.shadow
            self.scale = scale
            self.layer = layer
        }
    }

    private func mesh(_ curl: PageCurl) -> [Vertex] {
        var out: [Vertex] = []
        out.reserveCapacity((Self.columns + 1) * (Self.rows + 1))
        for r in 0...Self.rows {
            let v = CGFloat(r) / CGFloat(Self.rows)
            for c in 0...Self.columns {
                let u = CGFloat(c) / CGFloat(Self.columns)
                let p = curl.point(u: u, v: v)
                out.append(Vertex(x: p.position.x, y: p.position.y, z: p.position.z, angle: p.angle, u: Float(u), v: Float(v)))
            }
        }
        return out
    }

    private func multisampled(width: Int, height: Int) -> (color: MTLTexture, depth: MTLTexture)? {
        if let c = colorTexture, let d = depthTexture, c.width == width, c.height == height { return (c, d) }
        func make(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.textureType = .type2DMultisample
            d.sampleCount = Self.samples
            d.usage = .renderTarget
            // Only needed while a frame is drawn; Apple's own chips never have to store it at all.
            d.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
            return device.makeTexture(descriptor: d)
        }
        colorTexture = make(Self.pixelFormat)
        depthTexture = make(.depth32Float)
        guard let c = colorTexture, let d = depthTexture else { return nil }
        return (c, d)
    }

    /// The sheet's silhouette dropped onto the calendar below, blurred: one pixel per point is plenty.
    private func shadowMask(_ vertices: MTLBuffer, _ uniforms: inout Uniforms, viewSize: CGSize, commands: MTLCommandBuffer) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.shadowFormat, width: max(1, Int(viewSize.width)),
                                                         height: max(1, Int(viewSize.height)), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let sharp = device.makeTexture(descriptor: d), let soft = device.makeTexture(descriptor: d) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = sharp
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(maskPipeline)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0)
        encoder.endEncoding()
        blur.encode(commandBuffer: commands, sourceTexture: sharp, destinationTexture: soft)
        return soft
    }

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex { float x, y, z, angle, u, v; };

    struct Uniforms {
        float2 viewSize, origin, pageSize;
        float viewDistance, radius;
        float4 back;
        float shading, shadow, scale;
        int layer, count, unused[3];
    };

    typedef array<texture2d<float>, \(most)> Shadows;
    // Light from above and in front: the higher the paper, the lower down its shadow falls.
    constant float slant = 0.24;

    // How much shadow lies on a point that is `z` above the calendar, seen at `p` in the view. Only paper that is
    // higher than the point can put it in the shade. `self` is the sheet the point is on, -1 on the calendar.
    static float shade(float2 p, float z, int self, Shadows shadows, sampler s, constant Uniforms &u) {
        float2 uv = (p + float2(0, max(z, 0.0) * slant)) / u.viewSize;
        float most = 0, sum = 0;
        for (int i = 0; i < u.count; i++) {
            if (i == self) continue;
            float2 found = shadows[i].sample(s, uv).rg;
            float dark = found.r;
            if (self >= 0) dark *= smoothstep(0.0, 24.0, found.g / max(found.r, 0.001) - z);
            most = max(most, dark);
            sum += dark;
        }
        return min(most + (sum - most) * 0.35, 1.0) * u.shadow;
    }

    // Points from the page's top left corner to clip space.
    static float4 place(float2 p, float w, constant Uniforms &u) {
        float2 ndc = ((u.origin + p) / u.viewSize * 2 - 1) * float2(1, -1);
        return float4(ndc * w, 0, w);
    }

    struct SheetOut {
        float4 position [[position]];
        float2 uv;
        float angle;
        float z;
        float y;
    };

    vertex SheetOut sheetVertex(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        Vertex v = vertices[id];
        float w = 1 - v.z / u.viewDistance;
        float2 centre = u.pageSize * 0.5;
        float2 p = centre + (float2(v.x, v.y) - centre) / w;
        SheetOut out;
        out.position = place(p, w, u);
        out.position.z = (0.5 - (v.z + float(u.layer) * 0.4) / (u.viewDistance * 2)) * w;
        out.uv = float2(v.u, v.v);
        out.angle = v.angle;
        out.z = v.z;
        out.y = p.y;
        return out;
    }

    struct SheetPixel {
        float4 color [[color(0)]];
        uint samples [[sample_mask]];
    };

    fragment SheetPixel sheetFragment(SheetOut in [[stage_in]], bool printed [[front_facing]], texture2d<float> page [[texture(0)]],
                                      Shadows shadows [[texture(1)]], sampler s [[sampler(0)]], constant Uniforms &u [[buffer(1)]]) {
        // Over the top and falling: whatever hangs below the rings is behind the calendar.
        if (in.z < 0 && in.y > 0) discard_fragment();
        float4 ink = page.sample(s, in.uv);
        // The round corners cover part of a pixel's samples, so another sheet can show in the others.
        uint covered = uint(ink.a * 4 + 0.5);
        if (covered == 0) discard_fragment();
        // Darkest where the sheet is edge-on, light again once it lies on its back.
        float light = 1 - u.shading * sin(min(in.angle, M_PI_F));
        light *= 1 - shade(in.position.xy / u.scale, in.z, u.layer, shadows, s, u);
        SheetPixel out;
        out.color = float4((printed ? ink.rgb / ink.a : u.back.rgb) * light, 1);
        out.samples = (1u << covered) - 1;
        return out;
    }

    struct MaskOut {
        float4 position [[position]];
        float strength;
        float height;
    };

    vertex MaskOut maskVertex(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        Vertex v = vertices[id];
        MaskOut out;
        out.height = max(v.z, 0.0);
        out.position = place(float2(v.x, v.y + out.height * slant), 1, u);
        out.strength = smoothstep(0.0, u.radius * 0.35, out.height) * mix(1.0, 0.7, saturate(out.height / (u.radius * 2)));
        return out;
    }

    fragment float2 maskFragment(MaskOut in [[stage_in]]) { return float2(in.strength, in.strength * in.height); }

    vertex float4 shadowVertex(uint id [[vertex_id]]) {
        return float4(float2((id << 1) & 2, id & 2) * float2(2, -2) + float2(-1, 1), 0, 1);
    }

    fragment float4 shadowFragment(float4 position [[position]], Shadows shadows [[texture(1)]], sampler s [[sampler(0)]],
                                   constant Uniforms &u [[buffer(1)]]) {
        return float4(0, 0, 0, shade(position.xy / u.scale, 0, -1, shadows, s, u));
    }
    """
}
