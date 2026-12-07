import WebKit

/// Scripts injected into every page to keep WebKit features this app cannot support from
/// reaching the system.
enum WebCompatibility {
    /// Passkey autofill ("conditional mediation", `autocomplete="username webauthn"`) is only
    /// served to Safari and approved default browsers. In an embedded WKWebView, focusing such a
    /// field (e.g. authentik's identification stage) crashed UIKit's touch handling on iOS 27.
    /// Sites detect support with `isConditionalMediationAvailable()` / `getClientCapabilities()`,
    /// so reporting "not available" makes them show their regular login form. Explicit passkey
    /// sign-in (a button calling `navigator.credentials.get` without mediation) is unaffected.
    static let disableConditionalMediation = """
    (function () {
      try {
        var PKC = window.PublicKeyCredential;
        if (PKC) {
          Object.defineProperty(PKC, 'isConditionalMediationAvailable', {
            configurable: true, writable: true,
            value: function () { return Promise.resolve(false); }
          });
          if (typeof PKC.getClientCapabilities === 'function') {
            var original = PKC.getClientCapabilities.bind(PKC);
            Object.defineProperty(PKC, 'getClientCapabilities', {
              configurable: true, writable: true,
              value: function () {
                return original().then(function (caps) {
                  var copy = Object.assign({}, caps);
                  copy.conditionalGet = false;
                  copy.conditionalCreate = false;
                  return copy;
                });
              }
            });
          }
        }
        var creds = navigator.credentials;
        if (creds && typeof creds.get === 'function') {
          var get = creds.get.bind(creds);
          creds.get = function (options) {
            if (options && options.mediation === 'conditional') {
              // Behave like a conditional request the user never answers.
              return new Promise(function (resolve, reject) {
                var signal = options.signal;
                if (signal) {
                  if (signal.aborted) { reject(signal.reason || new DOMException('Aborted', 'AbortError')); return; }
                  signal.addEventListener('abort', function () {
                    reject(signal.reason || new DOMException('Aborted', 'AbortError'));
                  });
                }
              });
            }
            return get(options);
          };
        }
      } catch (e) {}
    })();
    """

    static func install(into controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: disableConditionalMediation,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false,
                                              in: .page))
    }
}
