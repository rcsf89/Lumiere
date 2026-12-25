# HTTP redirects and credentials

`Sources/LumiereProviders/Contracts/HTTP.swift`.

- `URLSessionTransport` **does not follow a redirect to another origin** (scheme, host, and port), or from HTTPS to HTTP. It refuses before creating the second request and returns a network error without secrets. It compares against both the original request and the preceding hop.
- Same-origin redirects retain the headers.
- When encoding an `HTTPRequest`, the URL's username and password are removed; sensitive headers appear as `<redacted>`. Older JSON still decodes.
