# TeslaBLEKeyKit — vendored patches (MyNv build-13, build-23)

Upstream: `misakatao/TeslaBLEKeyKit` 0.1.0 (commit `e186c5a`, MIT).
Copied into `Vendor/TeslaBLEKeyKit` (Sources, LICENSE, trimmed Package.swift) so MyNv can
carry the BLE receive/diagnostic fixes below. All changes are limited to what MyNv needs.

## Why

MyNv build-12 logged:

```
[13:52:37] 차량 연결 완료
[13:52:48] 데이터 수신 오류: 차량 응답 시간이 초과됐습니다. (재시도)
[13:53:21] 차량 응답이 없어 연결을 해제합니다: 차량 응답 시간이 초과됐습니다.
```

Connection + VCSEC handshake + Infotainment handshake all succeeded, then the first
`getVehicleData()` timed out after the 10 s command timeout.

## Patches

1. **`BLEFramer.maximumMessageSize` 1024 → 65535, `chunkTimeout` 1 s → 5 s**
   (`Sources/TeslaBLEKeyKitBLE/BLEFramer.swift`)
   The frame length prefix is 2 bytes; real vehicle-data responses can exceed 1 KB.
   Upstream threw `invalidFrame` for length > 1024, which also hit the next patch's path
   where the RX stream was finished permanently.

2. **Framer error no longer kills the RX stream** (`Sources/TeslaBLEKeyKitBLE/BLEConnection.swift`)
   Upstream called `receiveContinuation?.finish()` on any framer error, silently ending the
   dispatcher's listen loop so every later response turned into a timeout. Now only the
   framer buffer is reset and reception continues.

3. **Session handshake bounded by `sessionTimeout`**
   (`Sources/TeslaBLEKeyKit/TeslaDispatcher.swift` `startSession`)
   Upstream retried forever when the vehicle never answered (e.g. infotainment asleep), so
   the app's "connecting" state could hang. Now throws `TeslaError.timeout` at the deadline
   and logs elapsed ms on success.

4. **Inbound replies are no longer dropped silently** (`TeslaDispatcher.process`)
   - If the echoed `requestUuid`/routing address does not match a pending handler, fall back
     to the single pending handler of the same domain (and log it).
   - If AES-GCM decryption fails, the raw inbound message is still yielded to the caller so
     the vehicle's `signedMessageStatus` fault code (for example fault 28
     `REQUIRES_RESPONSE_ENCRYPTION` or fault 25 `RESPONSE_MTU_EXCEEDED`) is surfaced
     instead of hiding behind a 10 s timeout.

5. **`startInfotainmentSession(timeout:)` optional timeout**
   (`Sources/TeslaBLEKeyKit/TeslaVehicle.swift`)

6. **`sendVehicleAction` always authorises with AES-GCM (`.gcm`)**
   (`TeslaVehicle.swift`) — infotainment data requests require response encryption.

7. **VCSEC command completion** (`TeslaVehicle.swift`, `moveClosure` / `executeRKEAction`)
   Upstream's completion closure returned `(false, nil)` on `commandStatus`, making every
   VCSEC command wait for the full 10 s timeout after a successful acknowledgement. Now
   completes on the first `commandStatus` (errors are still thrown by `vcsecResponse`).
   MyNv's read-only connect path does not call `wakeVehicle()` any more.

8. **Log forwarding** (`Sources/TeslaBLEKeyKitCore/Log.swift`)
   Posts `Notification.Name.teslaBLEKeyLog` for `info`+ (upstream only posted `error`+), so
   MyNv's in-app log can show session progress and BLE errors.

## MyNv app-side changes that pair with these patches

- `TeslaCluster/Services/VehicleController.swift`: reads ONE state category per message
  (DRIVE every 1 s; CHARGE 10 s; CLIMATE/CLOSURES/TIRE 15 s) using `sendVehicleAction`
  instead of the bundled 12-category `getVehicleData()` (combined responses exceed the BLE
  response MTU → fault 25 / large frame). Removed `wakeVehicle()` (read-only connection,
  차 신호 허락 규칙). Detailed step/category timing logs + library log forwarding.
- `TeslaCluster/Services/VehicleDataMapper.swift`: `merge(_:into:)` merges partial
  category responses into one snapshot instead of rebuilding it from scratch.

---

# build-23 (v4.0.10 / build 16) — VCSEC session handshake: fault handling + full diagnostics

## Real-car evidence (MyNv build-22, 2027-01-02 22:58)

```
[22:58:05] BLE: Starting session for domain vehicleSecurity
[22:58:05] BLE: Session handshake awaiting session info for domain vehicleSecurity
... (every ~1 s, 15 times)
[22:58:20] BLE: Session handshake timed out for domain vehicleSecurity after 15002ms
```

Every retry got a reply in under 1 s (otherwise `firstValue(timeout:)` would have thrown
`TeslaError.timeout` and no "awaiting" line would be printed at that moment), the reply matched
the pending handler exactly (no `fallback`/`dropped` line), and nothing hit an error branch in
`process()`. So VCSEC answered every SessionInfoRequest with a `RoutableMessage` that was **not**
`payload.session_info` + `signature_data.session_info_tag` (most likely a `signedMessageStatus`
fault with an empty payload), and the library silently threw it away 15 times. `IMG_7609`
(18:15:44, build-21) shows the same flow reaching the `AES_GCM_Response_data` branch and throwing
`noSession` (yielded raw by patch 4) — again a non-sessionInfo reply.

Compared against the official Go client (`teslamotors/vehicle-command`
`internal/dispatcher/dispatcher.go` `tryStartSession`, `pkg/protocol/error.go` `GetError`):

- `SessionInfoRequest` fields (`to_destination.domain`, fresh random 16-byte
  `from_destination.routing_address` for VCSEC, `public_key`, empty `challenge`, 16-byte `uuid`,
  `flags=0`) and the HMAC metadata (`TAG_SIGNATURE_TYPE=HMAC`,
  `TAG_PERSONALIZATION=VIN`, `TAG_CHALLENGE=request uuid`, `0xFF` terminator) in this library
  already match the official protocol byte for byte.
- **The divergence is error handling**: Go calls `protocol.GetError(reply)` on the first reply
  and aborts the handshake on a vehicle fault (e.g. `UNKNOWN_KEY_ID` → `ErrKeyNotPaired`) or a
  non-OK `SessionInfo.status` (e.g. `KEY_NOT_ON_WHITELIST`); this library ignored the reply and
  kept re-requesting until the 15 s timeout, hiding the reason. Go also waits on the domain's
  `readySignal` (up to `RetryInterval`) after a clean reply instead of immediately firing the
  next request.

## Patches (build-23)

9. **Handshake faults end the handshake (aligns with Go `GetError`)**
   (`Sources/TeslaBLEKeyKit/TeslaDispatcher.swift` `startSession` / `vehicleFaultError`)
   - `signed_message_fault` → `UNKNOWN_KEY_ID`(3) = `TeslaError.keyNotPaired`; other faults =
     `TeslaError.protocolFault(code)` (retryable codes 1,2,5,6,11,15,17,20 are retried like Go's
     `retriableErrors`; the rest fail fast).
   - `SessionInfo.status` → `KEY_NOT_ON_WHITELIST` = `keyNotPaired`; other non-OK statuses =
     `malformedResponse("session info status N")`.
   - `operation_status` `WAIT` → `vehicleBusy` (retry), unknown → `malformedResponse`.
   - After a clean reply the loop waits up to `retryInterval` for `session.isReady` (Go's
     `readySignal` wait) and keeps one attempt per `retryInterval`; a no-reply timeout no longer
     busy-loops without sleeping.
   - Fail-fast means a `keyNotPaired` refusal now surfaces in ~1 s with the Korean guidance in
     `VehicleController` instead of a 15 s "응답 시간 초과".

10. **Every handshake reply is now visible in `로그 복사`** (`TeslaDispatcher.swift`)
    - `checkForSessionUpdate`: when `session.isReady == false`, logs at **error** level (so the
      app's log filter always keeps it) for: payload not `sessionInfo` (includes payload case +
      byte size, sigType case + field sizes, opStatus, fault, requestUuid/toAddress/fromAddress
      byte counts, `hasSessionInfoTag`, first 96 raw bytes hex), handler expired (age vs
      maxLatency), `sessionInfo` without `sessionInfo_tag`, and `processHello` failures.
    - `startSession`: logs the first reply of every kind (`payload=… sigType=… opStatus=… fault=…
      requestUuid=…B toDest=… fromDest=… derivedError=…`) at error level; repeated identical
      replies are capped (first 3, then every 5th) so the 300-line log is not flooded.
    - `process`: the `fallback`/`dropped`/`Process response failed` lines now include payload and
      sigType summaries too.
    - The inbound `request_uuid` is preferred as the session-info HMAC challenge (protocol.md
      `TAG_CHALLENGE` = session info request UUID, Go passes `message.GetRequestUuid()`); if VCSEC
      omits the echo, the library now falls back to the UUID it actually sent (stored on
      `ResponseReceiver.requestUUID`) and logs which one was used.

11. **`TeslaSession` validation reasons** (`Sources/TeslaBLEKeyKit/TeslaSession.swift`)
    - `init` / `updateSignedSessionInfo`: protobuf decode failure, `status != OK`
      (`KEY_NOT_ON_WHITELIST` → `keyNotPaired`), ECDH key agreement failure, public-key change,
      and HMAC mismatch (challenge/expected/received summaries, epoch, clockTime, counter, status,
      key lengths) are logged at error level with all field details.

12. **`VehicleController.ingestLibraryLog` keeps the whole diagnostic message**
    (`TeslaCluster/Services/VehicleController.swift`)
    - build-22 kept only the text after the LAST `): ` (turning
      `Process response failed for domain … : TeslaError (…)` into just `TeslaError (…)`); now
      everything after the first `): ` is kept.
    - Info-level library lines pass when they contain `payload`, `fault`, `handshake`, `session`,
      `fallback`, `hello`, `dropped`, `sigType`, `opStatus`, or the standalone word `tag`.

## Checked and unchanged (matches official)

- `from_destination.routing_address`: fresh random 16 B per VCSEC request (Go `dispatcher.Send`),
  fixed per-connection address + uuid matching for infotainment — same as this library.
- `SessionInfoRequest.challenge`: left empty (Go `dispatcher.SessionInfoRequest`).
- `expired(maxLatency:)`: 4 s (`ble.maxLatency` in Go). A per-request handler cannot expire within
  its 1 s attempt window; it is only relevant for late/unsolicited session info.
- Handler fallback: `startSession` has at most one pending handler per domain
  (`defer receiver.close()` per iteration), so the single-handler fallback is unambiguous.
- Crypto: ECDH P-256 → SHA-1(x) → 16 B AES-GCM key, session-info HMAC key
  `HMAC-SHA256(K, "session info")`, metadata TLV + `0xFF` — identical to Go.
