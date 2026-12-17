import Foundation

/// Accept only local file URLs directed to this app. No script objects,
/// application references, alias resolution, shell strings or queries.
package enum RevealEvent {
    package static func urls(_ payload: NSAppleEventDescriptor) -> [URL]? {
        if payload.descriptorType == typeAEList {
            guard (1...8).contains(payload.numberOfItems) else { return nil }
            var result = [URL]()
            for i in 1...payload.numberOfItems {
                guard let item = payload.atIndex(i), let url = local(item) else { return nil }
                result.append(url)
            }
            return result
        }
        return local(payload).map { [$0] }
    }

    private static func local(_ descriptor: NSAppleEventDescriptor) -> URL? {
        guard descriptor.descriptorType == typeFileURL, descriptor.data.count <= 12_288,
              let url = descriptor.fileURLValue, url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.path.hasPrefix("/"),
              !url.absoluteString.lowercased().contains("%00") else { return nil }
        return url
    }
}
