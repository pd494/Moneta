import Foundation

extension TimeZone {
    public static func use(_ identifier: String?) {
        if let identifier { setenv("TZ", identifier, 1) } else { unsetenv("TZ") }
        NSTimeZone.resetSystemTimeZone()
    }
}
