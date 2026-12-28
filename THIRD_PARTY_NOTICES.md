# Third-party code and data

Second Calendar uses the following. Thank you to their authors.

| What | Used for | License |
|---|---|---|
| [6tail/lunar-swift](https://github.com/6tail/lunar-swift) | Chinese lunar dates, solar terms, traditional festivals | MIT, © 2023 6tail |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | Automatic updates | MIT, © Andy Matuschak, Elgato Systems, Kornel Lesiński and contributors |
| [NateScarlet/holiday-cn](https://github.com/NateScarlet/holiday-cn) | China's public holidays and make-up workdays (调休), from State Council notices | MIT, © NateScarlet |
| [国民の祝日 CSV](https://www8.cao.go.jp/chosei/shukujitsu/gaiyou.html), Cabinet Office of Japan | Japan's national holidays, including substitute holidays | Public Data License (政府標準利用規約 第2.0版, compatible with CC BY 4.0). 出典：内閣府ホームページ |
| [Simple Icons](https://github.com/simple-icons/simple-icons) | Shapes of the service icons on the subscriptions tab | CC0 1.0 |
| [fawazahmed0/exchange-api](https://github.com/fawazahmed0/exchange-api) | Exchange rates | CC0 1.0 |

US federal holidays are computed in code from 5 U.S.C. 6103 and need no data.

Holiday data bundled in `Sources/CalendarCore/BundledHolidays.swift` and `Data/raw/` comes from the two
sources above; the app downloads newer copies of the same files at runtime. The exchange rates bundled in
`Sources/CalendarCore/Money.swift` are replaced the same way.

CC0 covers the drawings in Simple Icons, not the trademarks they show. The names, marks and colors of the services
in `Data/services.json` belong to their owners. They are there only so that you can tell your own subscriptions
apart; Second Calendar isn't affiliated with, or endorsed by, any of them. If you own a mark and want it removed,
please open an issue. The icon of a website you type in yourself is fetched from that site to your Mac and isn't part of this repository.
