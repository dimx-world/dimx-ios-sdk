import Foundation

/// The key the engine signs in with, where the engine keeps it (core's AccountManager):
/// `<Library>/LocalStorage/device_key.json`, `{"account", "token", "install"}`. The page signed in
/// asks the backend for it and hands it over the bridge (WebInterface.js `setDeviceKey`); the engine
/// writes the file - whole or not at all - replaces it whenever the page hands it another, and
/// removes it when the account leaves. The same file as android-app's DeviceKeyFile reads.
///
/// Read here for the one thing on a phone that speaks to the backend with no engine in it: the
/// upload of a visit (VenueUpload), which sends the key as its request's bearer. Until December
/// 2026 the upload wrote the account's id into its request and was believed.
///
/// Read at every use and held nowhere, so what the engine did to the file a moment ago is what
/// counts. Never logged: a key is a sign-in.
enum DeviceKeyFile {
    private static let fileName = "device_key.json"
    /// A key file is a line; one far past that is not one.
    private static let maxBytes = 4096

    /// The engine's local storage under the app's Library directory: what the engine is created
    /// with (Context.initEngineInternal), and so where its key is.
    static func engineStorage(_ libPath: String) -> String {
        libPath + "/LocalStorage"
    }

    /// The key this phone's engine holds for the account, as `of` reads it.
    static func ofThisPhone(install: String, account: String) -> String {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return "" }
        return of(URL(fileURLWithPath: engineStorage(library.path), isDirectory: true), install: install, account: account)
    }

    /// The key this install holds for the account; "" when it holds none - nobody signed in, another
    /// account's, a file another install wrote (a backup restored here), or one that cannot be read:
    /// before the phone's first unlock after a restart it cannot.
    static func of(_ storage: URL, install: String, account: String) -> String {
        if account.isEmpty {
            return ""
        }
        let file = storage.appendingPathComponent(fileName, isDirectory: false)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber, size.intValue <= maxBytes,
              let data = try? Data(contentsOf: file),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            // Nothing of the file's text goes into a log.
            return ""
        }
        let token = json["token"] as? String ?? ""
        let written = json["install"] as? String ?? ""
        guard (json["account"] as? String ?? "") == account, isKey(token) else {
            return ""
        }
        // Where both are known: a visit recorded before installs were named in its file goes with the key there is.
        if !written.isEmpty && !install.isEmpty && written != install {
            return ""
        }
        return token
    }

    /// A key as the account service mints them - `dimx_` and 8 to 128 hex digits. Nothing else is offered to a backend.
    static func isKey(_ token: String) -> Bool {
        let prefix = "dimx_"
        guard token.hasPrefix(prefix) else { return false }
        let digits = token.utf8.dropFirst(prefix.utf8.count)
        guard digits.count >= 8, digits.count <= 128 else { return false }
        return digits.allSatisfy { ($0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9")) || ($0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "f")) }
    }
}
