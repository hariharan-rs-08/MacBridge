# ADR-014: Wire Framing and Serialization

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

Revision 1 defined an envelope with `payload: Data` and no operation
field, so a router could not tell requests apart, and JSON encoding
would base64 the payload a second time. Framing and serialization were
open decisions.

## Constraints

- Runs over a TLS byte stream on Wi-Fi and over a usbmuxd pipe.
- Must support requests, responses, server-pushed events, cancellation and heartbeats on one connection.
- Easy to inspect while debugging; easy to fuzz.
- No third-party networking stack needed.

## Options considered

| Option | For | Against |
|---|---|---|
| HTTPS request/response + SSE (PhoneBox) | Familiar, curl-friendly | Many connections; push is a second channel; iOS client in PhoneBox ended up polling |
| WebSocket (`NWProtocolWebSocket`) | Built-in framing and ping | HTTP upgrade adds nothing when there is no browser client |
| gRPC (grpc-swift) | Schemas, streaming | Large dependency, HTTP/2, code generation |
| Protobuf / CBOR frames | Compact | Harder to read in logs; tooling dependency |
| **Length-prefixed JSON frames** | Simple, Codable, readable, small framer | Larger than binary; needs our own framer |

## Decision

- Each frame: 4-byte big-endian unsigned length, then that many bytes of UTF-8 JSON (one envelope).
- Implemented as an `NWProtocolFramer` in `BridgeTransport`, so both transports share it.
- Maximum frame: 4 KiB before authentication, 1 MiB after. Larger frames close the connection. The 4 KiB cap protects the agent from unknown devices; the companion lifts it once TLS has verified the pinned agent key, since the `Welcome` can exceed 4 KiB.
- Envelope as in [4.2](../04-Low-Level-Design.md#42-message-envelope): flat header (`v`, `id`, `kind`, `op`, `re`, `stream`, `seq`, `idem`, `deadlineMs`, `sentAt`), typed nested `body`, or `error`.
- Two-step decode: header first, then the body type from the operation registry.
- Heartbeat every 10 s from each side; 3 missed heartbeats close the session.
- Version negotiation in `session.hello`: the companion sends its supported range, the agent picks the highest common version. The agent supports old companion versions for the window in [4.16](../04-Low-Level-Design.md#416-version-compatibility), because companion builds change rarely (ADR-020). `session.hello` also carries the companion's renderer level, supported primitives and locale.

## Consequences

- One connection carries everything, including pushed events.
- Frames are readable in debug logs (with redaction) and easy to build in fuzz tests.
- If profiling later shows JSON cost matters, a binary encoding can be added as a new protocol version without changing the framer.
- Switching to `NWProtocolWebSocket` would be a contained change in `BridgeTransport` if it is ever needed.

## Security and privacy

- Size limits before and after authentication bound memory use from unauthenticated peers.
- Strict decoding with no type names in payloads prevents type-confusion attacks.
- The framer is a fuzzing target in CI.
