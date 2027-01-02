# TeslaBLEKeyKit — vendored patches (MyNv build-13)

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
