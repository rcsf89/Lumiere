import LumiereCore

/// Accepted Invoke is not evidence that the external window entered or
/// left fullscreen. None of these outcomes authorizes another dispatch.
package enum VisibleWindowMenuInvocation: Equatable, Sendable {
    case notSent, invocationAccepted, possiblySent
}

package protocol WindowBoundVisibleMenuInvoking: Sendable {
    func invokeVisibleFullscreenMenu(_ item: ScreenElement,
                                    purpose: LocalVisibleMenuPurpose) async -> VisibleWindowMenuInvocation
}
