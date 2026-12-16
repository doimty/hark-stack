import UIKit
import CryptoKit

/// Media uses the displayed account's credentials, never the system cookie jar.
/// The memory cache is partitioned by session; credential text is not a cache key.
final class ImageLoader {
    static let shared = ImageLoader()
    private let cache = NSCache<NSString, UIImage>()
    private let configuration: URLSessionConfiguration
    private let proxyURL: () -> String?

    init(configuration: URLSessionConfiguration = .ephemeral,
         proxyURL: @escaping () -> String? = { AccountStore.shared.proxyUrl }) {
        self.configuration = configuration.copy() as! URLSessionConfiguration
        self.configuration.httpShouldSetCookies = false
        self.configuration.httpCookieStorage = nil
        self.configuration.urlCredentialStorage = nil
        self.configuration.urlCache = nil
        self.configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.configuration.timeoutIntervalForRequest = 30
        self.configuration.timeoutIntervalForResource = 60
        self.proxyURL = proxyURL
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    /// Rebuild redirected requests too, so cookies only travel to the Hark
    /// HTTPS origin and URLSession never adds another account's shared cookies.
    static func request(url: URL, cookieHeader: String?) -> URLRequest? {
        guard url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 30)
        request.httpShouldHandleCookies = false
        request.setValue(HarkAPI.safariUA, forHTTPHeaderField: "User-Agent")
        if url.host?.lowercased() == "app.hark.com", url.port == nil || url.port == 443 {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
        let cookieHeader: String?
        init(cookieHeader: String?) { self.cookieHeader = cookieHeader }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.flatMap { ImageLoader.request(url: $0, cookieHeader: cookieHeader) })
        }
    }

    func load(urlString: String, cookieHeader: String?, completion: @escaping (UIImage?) -> Void) {
        if urlString.hasPrefix("data:"),
           let comma = urlString.firstIndex(of: ","),
           let data = Data(base64Encoded: String(urlString[urlString.index(after: comma)...])) {
            completion(UIImage(data: data))
            return
        }
        guard let url = URL(string: urlString),
              let request = Self.request(url: url, cookieHeader: cookieHeader) else {
            completion(nil)
            return
        }
        let digest = SHA256.hash(data: Data((cookieHeader ?? "").utf8))
            .map { String(format: "%02x", $0) }.joined()
        let key = "\(digest):\(url.absoluteString)" as NSString
        if let cached = cache.object(forKey: key) {
            completion(cached)
            return
        }
        let config = configuration.copy() as! URLSessionConfiguration
        config.connectionProxyDictionary = proxyURL().flatMap(HarkAPI.proxyDictionary)
        // External presigned URLs need no Hark credential, even if redirected.
        let delegate = RedirectDelegate(cookieHeader: request.value(forHTTPHeaderField: "Cookie"))
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        session.dataTask(with: request) { [cache] data, response, error in
            let image: UIImage?
            if error == nil, let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode), let data {
                image = UIImage(data: data)
                if let image {
                    let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
                    cache.setObject(image, forKey: key, cost: cost)
                }
            } else {
                image = nil
            }
            DispatchQueue.main.async { completion(image) }
        }.resume()
        session.finishTasksAndInvalidate()
    }
}
