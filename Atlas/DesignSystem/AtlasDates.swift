import Foundation

enum AtlasDates {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return c
    }()
    static func string(_ day: Date) -> String { day.formatted(style) }
    static func timestamp(_ moment: Date, zone: TimeZone = .autoupdatingCurrent) -> String {
        var local = style
        local.timeZone = zone
        return moment.formatted(local)
    }
    static let style: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))
        style.timeZone = .gmt
        return style
    }()
    static func year(_ day: Date) -> Int { calendar.component(.year, from: day) }
}
