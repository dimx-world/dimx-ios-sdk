import Foundation

/// Which of the messages this phone shows were read, as the page says it (web-site's
/// services/MemberMessages, over WebInterface.js's `messagesRead`): {"dimension", "refs", "unread"}.
/// With none left unread it is every one of the dimension's; and with no dimension - nobody is signed
/// in any more, or the user turned the notifications off - every one there is. Android's shell reads
/// the same words (android-app's MessagesRead).
struct MessagesRead {
    /// Whose messages; empty for every dimension's.
    let dimension: String
    /// The messages read, by what a push calls them: its collapse id, which is the identifier iOS gives the notification.
    let refs: Set<String>
    /// How many of them the user has still not read.
    let unread: Int

    /// Nil for words that do not say it.
    init?(json: String) {
        guard let said = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let refs = said["refs"] as? [String], let unread = said["unread"] as? Int else {
            return nil
        }
        dimension = said["dimension"] as? String ?? ""
        self.refs = Set(refs)
        self.unread = unread
    }

    /// Whether a message the phone shows is one of those read.
    func has(_ ref: String, of dimension: String) -> Bool {
        (self.dimension.isEmpty || self.dimension == dimension) && (unread == 0 || refs.contains(ref))
    }

    /// The number on the icon of an app made for `dimensions`; nil where it is to stay as it is. Only an
    /// app made for one dimension has one: that of all of them would count whichever was said last.
    func badge(ofAppFor dimensions: [String]) -> Int? {
        guard dimensions.count == 1, dimension.isEmpty || dimension == dimensions[0] else { return nil }
        return unread
    }
}
