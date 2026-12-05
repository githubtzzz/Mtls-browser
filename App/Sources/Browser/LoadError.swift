import Foundation

struct LoadError: Equatable {
    enum Kind: Equatable {
        case clientCertificateRequired
        case clientCertificateRejected
        case serverUntrusted
        case offline
        case other
    }

    let url: URL?
    let code: Int
    let domain: String
    let message: String
    let kind: Kind

    init(url: URL?, error: NSError) {
        self.url = url
        code = error.code
        domain = error.domain
        message = error.localizedDescription
        guard error.domain == NSURLErrorDomain else {
            kind = .other
            return
        }
        switch error.code {
        case NSURLErrorClientCertificateRequired:
            kind = .clientCertificateRequired
        case NSURLErrorClientCertificateRejected:
            kind = .clientCertificateRejected
        case NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid,
             NSURLErrorSecureConnectionFailed:
            kind = .serverUntrusted
        case NSURLErrorNotConnectedToInternet,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorCannotFindHost,
             NSURLErrorCannotConnectToHost,
             NSURLErrorTimedOut,
             NSURLErrorDNSLookupFailed:
            kind = .offline
        default:
            kind = .other
        }
    }

    /// TLS errors where changing the client certificate may help.
    var isClientCertificateProblem: Bool {
        kind == .clientCertificateRequired || kind == .clientCertificateRejected
            || (domain == NSURLErrorDomain && code == NSURLErrorSecureConnectionFailed)
    }
}
