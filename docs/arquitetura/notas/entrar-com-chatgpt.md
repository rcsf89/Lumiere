# Sign in with ChatGPT

Use the user's own plan as the text provider (issue #7). Code: `Sources/LumiereProviders/ChatGPT/`, `Generators/ChatGPTSubscriptionGenerator.swift` (Responses API), `Runtime/Configuration/ChatGPTSubscriptionSupport.swift`, and `Mac/AppShell/ChatGPTSignIn.swift`.

## Decisions

- The app does not filter by plan: OpenAI decides, and a refusal is shown in Portuguese.
- `temperature`, `maxOutputTokens`, and `stopSequences` are not sent.
- **One refresh at a time per process** (`ChatGPTSessionGate`): the refresh token rotates on every use, so two parallel refreshes would invalidate the session. This is the exception to the no-singleton rule in portable targets: the gate keeps only the queue, not tokens, and is injectable. Saving, signing out, and refreshing use the same queue.
- A refresh is not canceled midway, to avoid losing the new token. In the last few minutes before expiry, a request may wait up to 30 s.
- Two Keychain items: the session (deleted on sign-out) and installation registration (kept for the next sign-in). On account switch, the new `client_id` remains pending until success.
- Sign-out deletes first, then revokes.
- The token goes only to OpenAI: the validator rejects a different address or a different provider pointing to these items.
- The callback listens only on loopback. An incorrect `state` gets 400 and the listener keeps waiting so a local page cannot derail sign-in. Timeout: 5 minutes.
- The ID token is verified (RS256 with a key of at least 2048 bits, issuer, audience, timestamps, and `nonce`).
- A 401 marks the tokens rejected and the sign-in option is offered again.

References: OpenAI's sign-in documentation, RFC 7636 (PKCE), RFC 7515, and RFC 6749.

Tests use responses constructed from the documentation. At implementation time (December 2026), no request was made with a real account.
