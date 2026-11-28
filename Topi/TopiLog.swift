import OSLog

enum TopiLog {
    static let auth = Logger(subsystem: "com.topi.app", category: "Auth")
    static let home = Logger(subsystem: "com.topi.app", category: "Home")
    static let search = Logger(subsystem: "com.topi.app", category: "Search")
    static let shorts = Logger(subsystem: "com.topi.app", category: "Shorts")
    static let player = Logger(subsystem: "com.topi.app", category: "Player")
    static let subscriptions = Logger(subsystem: "com.topi.app", category: "Subscriptions")
    static let library = Logger(subsystem: "com.topi.app", category: "Library")
    static let comments = Logger(subsystem: "com.topi.app", category: "Comments")
}
