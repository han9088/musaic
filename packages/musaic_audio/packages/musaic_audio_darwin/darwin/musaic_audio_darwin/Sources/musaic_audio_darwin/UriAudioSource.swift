import AVFoundation

final class UriAudioSource {
    let lazy: Bool
    let clip: ClippingAudioSource?
    private let url: URL
    private let request: SourceMessage
    private(set) lazy var asset = makeAsset()

    init(_ message: SourceMessage, lazy: Bool) throws {
        self.lazy = lazy
        let uri: SourceMessage
        if message.kind == .clipping {
            guard let child = message.children?.first, child.kind == .uri else {
                throw invalidSource("A clip requires a URI source")
            }
            uri = child
            clip = try ClippingAudioSource(message)
        } else {
            uri = message
            clip = nil
        }
        guard let address = uri.uri, let url = URL(string: address), url.scheme != nil else {
            throw invalidSource("Invalid audio URI")
        }
        self.url = url
        request = uri
    }

    /// Compare the URI child, including its identity, headers and timing options.
    /// An explicit reload of a new source at the same URL must still fetch it.
    func reuseAssetForClipChange(from old: UriAudioSource) -> Bool {
        guard clip != nil || old.clip != nil, request.id == old.request.id,
              url == old.url, request.headers == old.request.headers,
              request.preciseTiming == old.request.preciseTiming else { return false }
        asset = old.asset
        return true
    }

    private func makeAsset() -> AVURLAsset {
        var options: [String: Any] = [:]
        options[AVURLAssetPreferPreciseDurationAndTimingKey] = request.preciseTiming
        if let headers = request.headers, !headers.isEmpty {
            if #available(iOS 16, macOS 13, *), headers.count == 1,
               let agent = headers.first, agent.key.lowercased() == "user-agent" {
                options[AVURLAssetHTTPUserAgentKey] = agent.value
            } else {
                options["AVURLAssetHTTPHeaderFieldsKey"] = headers
            }
        }
        return AVURLAsset(url: url, options: options)
    }
}
