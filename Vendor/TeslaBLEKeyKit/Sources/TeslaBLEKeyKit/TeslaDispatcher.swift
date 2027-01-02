import Foundation
import SwiftProtobuf
#if !COCOAPODS
import TeslaBLEKeyKitCore
#endif
#if !COCOAPODS
import TeslaBLEKeyKitCrypto
#endif

final class TeslaDispatcher {
    private static let addressLength = 16
    private static let uuidLength = 16
    private static let defaultExpiration: TimeInterval = 5
    
    private let connector: VehicleConnector
    private let privateKey: TeslaPrivateKey?
    private let nonceMode: AESGCMNonceMode
    private let address: Data
    
    private let lock = NSLock()
    private var listenTask: Task<Void, Never>?
    private var sessions: [TeslaDomain: DomainSessionState] = [:]
    private var handlers: [ReceiverKey: ResponseReceiver] = [:]
    /// Diagnostic flood control for the session handshake: key -> number of times
    /// that kind of reply has been seen during the current handshake.
    private var handshakeLogCounts: [String: Int] = [:]
    
    init(
        connector: VehicleConnector,
        privateKey: TeslaPrivateKey?,
        nonceMode: AESGCMNonceMode
    ) throws {
        self.connector = connector
        self.privateKey = privateKey
        self.nonceMode = nonceMode
        self.address = try ByteUtilities.randomData(count: Self.addressLength)
    }
    
    func start() {
        lock.withLock {
            guard listenTask == nil else { return }
            Log.info("Dispatcher started")
            listenTask = Task { [weak self] in
                await self?.listen()
            }
        }
    }

    func stop() {
        let task = lock.withLock { () -> Task<Void, Never>? in
            let task = listenTask
            listenTask = nil
            return task
        }
        task?.cancel()
        Log.info("Dispatcher stopped")
    }
    
    func startSession(domain: TeslaDomain, timeout: TimeInterval) async throws {
        guard let privateKey else {
            throw TeslaError.missingPrivateKey
        }
        let session = sessionState(for: domain, privateKey: privateKey)
        if session.isReady {
            Log.debug("Session already ready for domain \(domain)")
            return
        }

        lock.withLock { handshakeLogCounts.removeAll() }
        Log.info("Starting session for domain \(domain)")
        // Bound the handshake by the configured timeout. Upstream retried
        // forever when the vehicle (infotainment asleep) never answered.
        let deadline = Date().addingTimeInterval(max(1, timeout))
        let startedAt = Date()
        var attempt = 0
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                let elapsed = Int(Date().timeIntervalSince(startedAt) * 1000)
                Log.error("Session handshake timed out for domain \(domain) after \(elapsed)ms (attempts=\(attempt))")
                throw TeslaError.timeout
            }
            attempt += 1
            let cycleStart = Date()
            let receiver = try await requestSessionInfo(domain: domain, publicKey: privateKey.publicKey)
            defer { receiver.close() }
            var reply: UniversalMessage_RoutableMessage? = nil

            do {
                reply = try await receiver.messages().firstValue(
                    timeout: min(connector.retryInterval, max(0.2, remaining))
                )
            } catch {
                if session.isReady {
                    Log.info("Session established for domain \(domain) in \(Int(Date().timeIntervalSince(startedAt) * 1000))ms")
                    return
                }
                if let teslaError = error as? TeslaError, teslaError == .timeout {
                    Log.debug("Session handshake no reply yet for domain \(domain) (attempt \(attempt))")
                } else if shouldRetry(error) {
                    Log.debug("Session handshake retrying for domain \(domain):", Log.errorSummary(error))
                } else {
                    Log.error("Session setup failed for domain \(domain) (attempt \(attempt), \(Int(Date().timeIntervalSince(startedAt) * 1000))ms):", Log.errorSummary(error))
                    throw error
                }
            }

            if session.isReady {
                Log.info("Session established for domain \(domain) in \(Int(Date().timeIntervalSince(startedAt) * 1000))ms")
                return
            }

            if let reply {
                // Official Go client (dispatcher.tryStartSession) runs protocol.GetError(reply)
                // and aborts the handshake on a vehicle fault or a non-OK SessionInfo status
                // instead of silently spinning until the timeout. Mirror that here.
                let replyError = vehicleFaultError(from: reply)
                logHandshakeReply(reply, domain: domain, attempt: attempt, derivedError: replyError)
                if let replyError {
                    if shouldRetry(replyError) {
                        Log.debug("Session handshake temporary fault for domain \(domain), retrying:", Log.errorSummary(replyError))
                    } else {
                        Log.error("Session handshake rejected for domain \(domain) after \(Int(Date().timeIntervalSince(startedAt) * 1000))ms (attempt \(attempt)):", Log.errorSummary(replyError))
                        throw replyError
                    }
                } else {
                    // A clean reply that was not the session info itself (e.g. a session-info
                    // message arriving as a follow-up). Give it up to retryInterval to become
                    // ready before asking again, like the Go client's readySignal wait.
                    let wait = min(connector.retryInterval, max(0, deadline.timeIntervalSinceNow))
                    if await waitForSessionReady(session, maxWait: wait) {
                        Log.info("Session established for domain \(domain) in \(Int(Date().timeIntervalSince(startedAt) * 1000))ms")
                        return
                    }
                    let gate = handshakeLogAllowed("awaiting:\(domain.rawValue)")
                    if gate.allowed {
                        Log.info("Session handshake awaiting session info for domain \(domain) (attempt \(attempt), payload=\(payloadSummary(reply)), sigType=\(sigTypeSummary(reply)), fault=\(reply.signedMessageStatus.signedMessageFault.rawValue))")
                    }
                }
            }

            try Task.checkCancellation()
            // Keep one attempt per retryInterval overall: the reply wait above already
            // consumed part of the interval.
            let slept = Date().timeIntervalSince(cycleStart)
            let sleep = min(connector.retryInterval, max(0, deadline.timeIntervalSinceNow)) - slept
            if sleep > 0 {
                try await Task.sleep(nanoseconds: UInt64(sleep * 1_000_000_000))
            }
        }
    }
    
    func send(
        _ message: UniversalMessage_RoutableMessage,
        auth: AuthMethod,
        timeout: TimeInterval
    ) async throws -> ResponseReceiver {
        guard lock.withLock({ listenTask != nil }) else {
            throw TeslaError.notConnected
        }

        var command = message
        let domain = command.toDestination.domain
        guard domain != .broadcast else {
            throw TeslaError.malformedResponse("cannot send without a destination domain")
        }

        let uuid = try ByteUtilities.randomData(count: Self.uuidLength)
        let routingAddress: Data
        var receiverUUID = Data()
        if domain == .vehicleSecurity {
            routingAddress = try ByteUtilities.randomData(count: Self.addressLength)
        } else {
            routingAddress = address
            receiverUUID = uuid
        }

        command.uuid = uuid
        command.fromDestination.routingAddress = routingAddress

        if auth != .none {
            let session = lock.withLock { sessions[domain] }
            guard let session, session.isReady else {
                throw TeslaError.noSession(domain)
            }
            try session.authorize(
                message: &command,
                method: auth,
                expiresIn: timeout > 0 ? timeout : Self.defaultExpiration
            )
        }

        let requestID = lock.withLock { sessions[domain]?.requestID(for: command) } ?? Data()
        let key = ReceiverKey(address: routingAddress, uuid: receiverUUID, domain: domain)
        let receiver = ResponseReceiver(key: key, requestID: requestID, requestUUID: uuid, dispatcher: self)
        lock.withLock {
            handlers[key] = receiver
        }

        do {
            let bytes = try command.serializedData()
            Log.debug("Sending to domain \(domain), auth=\(auth), \(Log.dataSummary(bytes))")
            try await connector.send(bytes)
            return receiver
        } catch {
            close(receiver)
            throw error
        }
    }
    
    func close(_ receiver: ResponseReceiver) {
        lock.withLock {
            handlers.removeValue(forKey: receiver.key)
        }
    }
    
    private func requestSessionInfo(domain: TeslaDomain, publicKey: Data) async throws -> ResponseReceiver {
        var request = UniversalMessage_RoutableMessage()
        request.toDestination.domain = domain
        request.sessionInfoRequest.publicKey = publicKey
        return try await send(request, auth: .none, timeout: Self.defaultExpiration)
    }
    
    private func listen() async {
        for await bytes in connector.receiveMessages() {
            if Task.isCancelled { return }
            do {
                let message = try UniversalMessage_RoutableMessage(serializedBytes: bytes)
                process(message, rawBytes: bytes)
            } catch {
                Log.debug("Failed to parse inbound message:", Log.errorSummary(error))
                continue
            }
        }
    }

    private func process(_ inbound: UniversalMessage_RoutableMessage, rawBytes: Data = Data()) {
        var message = inbound
        var key = receiverKey(for: message)

        // Some replies arrive without the echoed request UUID (or with a
        // different routing address). Fall back to the pending handler for the
        // same domain instead of silently dropping the reply, which the caller
        // can only observe as a timeout. See PATCHES.md (build-13).
        if key == nil || lock.withLock({ handlers[key!] }) == nil {
            let address = message.toDestination.routingAddress
            let domain = message.fromDestination.domain
            key = lock.withLock {
                if let exact = handlers.keys.first(where: { $0.address == address && $0.domain == domain }) {
                    return exact
                }
                let sameDomain = handlers.keys.filter { $0.domain == domain }
                return sameDomain.count == 1 ? sameDomain.first : nil
            }
            if let key {
                Log.info("Inbound matched by fallback: domain=\(key.domain), requestUuid=\(message.requestUuid.count)B, address=\(message.toDestination.routingAddress.count)B, payload=\(payloadSummary(message)), sigType=\(sigTypeSummary(message)), fault=\(message.signedMessageStatus.signedMessageFault.rawValue)")
            }
        }

        guard let key, let handler = lock.withLock({ handlers[key] }) else {
            Log.error("Inbound message dropped: no handler, domain=\(message.fromDestination.domain), payload=\(payloadSummary(message)), sigType=\(sigTypeSummary(message)), opStatus=\(message.signedMessageStatus.operationStatus.rawValue), fault=\(message.signedMessageStatus.signedMessageFault.rawValue), requestUuid=\(message.requestUuid.count)B, address=\(message.toDestination.routingAddress.count)B")
            return
        }

        checkForSessionUpdate(message: message, handler: handler, rawBytes: rawBytes)

        do {
            if case .aesGcmResponseData? = message.signatureData.sigType {
                let session = lock.withLock { sessions[key.domain] }
                guard let session else {
                    throw TeslaError.noSession(key.domain)
                }
                let counter = try session.decrypt(message: &message, requestID: handler.requestID)
                if !handler.antiReplay.update(counter) {
                    Log.fault("Replayed response detected, counter=\(counter), domain \(key.domain)")
                    throw TeslaError.replayedResponse
                }
            }
            handler.yield(message)
        } catch {
            // Yield the raw inbound message even when decryption fails so a
            // vehicle fault (e.g. fault 28 REQUIRES_RESPONSE_ENCRYPTION or
            // fault 25 RESPONSE_MTU_EXCEEDED) reaches the caller as a fault
            // code instead of hiding behind a 10s timeout.
            Log.error("Process response failed for domain \(key.domain) (fault=\(inbound.signedMessageStatus.signedMessageFault.rawValue), payload=\(payloadSummary(inbound)), sigType=\(sigTypeSummary(inbound)), yielding raw):", Log.errorSummary(error))
            handler.yield(inbound)
        }
    }
    
    private func receiverKey(for message: UniversalMessage_RoutableMessage) -> ReceiverKey? {
        let domain = message.fromDestination.domain
        var uuid = Data()
        if domain != .vehicleSecurity {
            guard message.requestUuid.count == Self.uuidLength else {
                return nil
            }
            uuid = message.requestUuid
        }
        let address = message.toDestination.routingAddress
        guard address.count == Self.addressLength else {
            return nil
        }
        return ReceiverKey(address: address, uuid: uuid, domain: domain)
    }
    
    private func checkForSessionUpdate(
        message: UniversalMessage_RoutableMessage,
        handler: ResponseReceiver,
        rawBytes: Data = Data()
    ) {
        let domain = handler.key.domain
        let session = lock.withLock { sessions[domain] }
        let sessionReady = session?.isReady ?? false
        let faultRaw = message.signedMessageStatus.signedMessageFault.rawValue
        let opRaw = message.signedMessageStatus.operationStatus.rawValue

        guard case .sessionInfo(let encodedInfo)? = message.payload else {
            // Every non-session-info reply during the handshake used to vanish
            // without a trace (the caller only saw "awaiting session info").
            if !sessionReady {
                let gate = handshakeLogAllowed("payload:\(domain.rawValue)")
                if gate.allowed {
                    Log.error("Handshake reply is not sessionInfo #\(gate.count) domain=\(domain) payload=\(payloadSummary(message)) sigType=\(sigTypeSummary(message)) opStatus=\(opRaw) fault=\(faultRaw) requestUuid=\(message.requestUuid.count)B toAddress=\(message.toDestination.routingAddress.count)B fromAddress=\(message.fromDestination.routingAddress.count)B hasSessionInfoTag=\(hasSessionInfoTag(message)) raw=\(Log.dataSummary(rawBytes, maxBytes: 96))")
                }
            }
            return
        }

        guard !handler.expired(maxLatency: connector.allowedLatency) else {
            let ageMs = Int(Date().timeIntervalSince(handler.sentAt) * 1000)
            let gate = handshakeLogAllowed("expired:\(domain.rawValue)")
            if gate.allowed {
                Log.error("Session info discarded (handler expired) #\(gate.count) domain=\(domain) age=\(ageMs)ms maxLatency=\(Int(connector.allowedLatency * 1000))ms requestUuid=\(message.requestUuid.count)B sessionInfo=\(encodedInfo.count)B sigType=\(sigTypeSummary(message)) fault=\(faultRaw)")
            }
            return
        }

        guard case .sessionInfoTag(let sessionInfoTag)? = message.signatureData.sigType else {
            let gate = handshakeLogAllowed("tag:\(domain.rawValue)")
            if gate.allowed {
                Log.error("Session info missing sessionInfoTag #\(gate.count) domain=\(domain) sigType=\(sigTypeSummary(message)) payload=\(payloadSummary(message)) opStatus=\(opRaw) fault=\(faultRaw) requestUuid=\(message.requestUuid.count)B hasSessionInfoTag=\(hasSessionInfoTag(message)) sessionInfo=\(encodedInfo.count)B raw=\(Log.dataSummary(rawBytes, maxBytes: 96))")
            }
            return
        }

        guard let session else {
            Log.error("Session info arrived for unregistered session domain=\(domain) sessionInfo=\(encodedInfo.count)B")
            return
        }

        // protocol.md: TAG_CHALLENGE is the UUID of the session info request.
        // Vehicles normally echo it in request_uuid (official dispatcher.go uses
        // message.GetRequestUuid()). VCSEC does not always populate request_uuid
        // on responses, so if the echo is missing, verify against the UUID we
        // actually sent for this request.
        let challenge: Data
        if !message.requestUuid.isEmpty {
            challenge = message.requestUuid
        } else if !handler.requestUUID.isEmpty {
            challenge = handler.requestUUID
            Log.info("Session info requestUuid empty, using sent UUID as challenge domain=\(domain) challenge=\(Log.dataSummary(challenge))")
        } else {
            Log.error("Session info has neither requestUuid nor sent UUID domain=\(domain) sessionInfo=\(encodedInfo.count)B tagLen=\(sessionInfoTag.tag.count)B")
            return
        }

        do {
            try session.processHello(
                challenge: challenge,
                encodedInfo: encodedInfo,
                tag: sessionInfoTag.tag
            )
            Log.info("Session info processed for domain \(domain) (challenge=\(Log.dataSummary(challenge)), tagLen=\(sessionInfoTag.tag.count)B, sessionInfo=\(encodedInfo.count)B)")
        } catch {
            let gate = handshakeLogAllowed("hello:\(domain.rawValue)")
            if gate.allowed {
                Log.error("Session info processing failed #\(gate.count) domain=\(domain) challenge=\(Log.dataSummary(challenge)) tagLen=\(sessionInfoTag.tag.count)B sessionInfo=\(encodedInfo.count)B fault=\(faultRaw) error=\(Log.errorSummary(error))")
            }
            return
        }
    }
    
    private func sessionState(for domain: TeslaDomain, privateKey: TeslaPrivateKey) -> DomainSessionState {
        lock.withLock {
            if let session = sessions[domain] {
                return session
            }
            let session = DomainSessionState(
                privateKey: privateKey,
                vin: connector.vin,
                nonceMode: nonceMode
            )
            sessions[domain] = session
            return session
        }
    }

    // MARK: - Handshake diagnostics & fault handling

    /// Flood control: log the first `limit` occurrences of a reply kind in full,
    /// then only every 5th so a 15 s handshake cannot spam the 300-line app log.
    private func handshakeLogAllowed(_ kind: String, limit: Int = 3) -> (allowed: Bool, count: Int) {
        lock.withLock {
            let count = (handshakeLogCounts[kind] ?? 0) + 1
            handshakeLogCounts[kind] = count
            return (count <= limit || count % 5 == 0, count)
        }
    }

    private func logHandshakeReply(
        _ message: UniversalMessage_RoutableMessage,
        domain: TeslaDomain,
        attempt: Int,
        derivedError: TeslaError?
    ) {
        let gate = handshakeLogAllowed("reply:\(domain.rawValue)")
        guard gate.allowed else { return }
        let errorText = derivedError.map { Log.errorSummary($0) } ?? "none"
        Log.error("Session handshake reply #\(gate.count) domain=\(domain) attempt=\(attempt) payload=\(payloadSummary(message)) sigType=\(sigTypeSummary(message)) opStatus=\(message.signedMessageStatus.operationStatus.rawValue) fault=\(message.signedMessageStatus.signedMessageFault.rawValue) requestUuid=\(message.requestUuid.count)B toDest=\(destinationSummary(message.toDestination)) fromDest=\(destinationSummary(message.fromDestination)) hasSessionInfoTag=\(hasSessionInfoTag(message)) derivedError=\(errorText)")
    }

    /// Mirrors the official Go `protocol.GetError(reply)` used by `tryStartSession`:
    /// a vehicle fault or a non-OK SessionInfo status ends the handshake instead of
    /// being ignored until the 15 s timeout. Retryable faults are classified by
    /// `shouldRetry` (same list as Go's retriableErrors).
    private func vehicleFaultError(from message: UniversalMessage_RoutableMessage) -> TeslaError? {
        let fault = message.signedMessageStatus.signedMessageFault
        if fault != .rrorNone {
            if fault == .rrorUnknownKeyID {
                return .keyNotPaired
            }
            return .protocolFault(fault.rawValue)
        }
        if case .sessionInfo(let encoded)? = message.payload {
            guard let info = try? Signatures_SessionInfo(serializedBytes: encoded) else {
                return .malformedResponse("session info protobuf decode failed")
            }
            switch info.status {
            case .ok:
                break
            case .keyNotOnWhitelist:
                return .keyNotPaired
            default:
                return .malformedResponse("session info status \(info.status.rawValue)")
            }
        }
        switch message.signedMessageStatus.operationStatus {
        case .operationstatusOk:
            return nil
        case .operationstatusWait:
            return .vehicleBusy
        case .rror:
            return nil
        default:
            return .malformedResponse("operation status \(message.signedMessageStatus.operationStatus.rawValue)")
        }
    }

    private func waitForSessionReady(_ session: DomainSessionState, maxWait: TimeInterval) async -> Bool {
        if session.isReady { return true }
        guard maxWait > 0 else { return false }
        let end = Date().addingTimeInterval(maxWait)
        while true {
            if session.isReady { return true }
            let remaining = end.timeIntervalSinceNow
            if remaining <= 0 { return session.isReady }
            if Task.isCancelled { return false }
            let step = min(0.05, remaining)
            try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
        }
    }

    private func hasSessionInfoTag(_ message: UniversalMessage_RoutableMessage) -> Bool {
        if case .sessionInfoTag? = message.signatureData.sigType { return true }
        return false
    }

    private func payloadSummary(_ message: UniversalMessage_RoutableMessage) -> String {
        switch message.payload {
        case .protobufMessageAsBytes(let data)?:
            return "protobufMessageAsBytes(\(data.count)B)"
        case .sessionInfoRequest(let request)?:
            return "sessionInfoRequest(publicKey=\(request.publicKey.count)B, challenge=\(request.challenge.count)B)"
        case .sessionInfo(let data)?:
            return "sessionInfo(\(data.count)B)"
        case nil:
            return "none"
        }
    }

    private func sigTypeSummary(_ message: UniversalMessage_RoutableMessage) -> String {
        guard let sub = message.subSigData else { return "none" }
        guard case .signatureData(let signature) = sub else { return "none" }
        switch signature.sigType {
        case .aesGcmPersonalizedData(let data)?:
            return "aesGcmPersonalized(epoch=\(data.epoch.count)B, nonce=\(data.nonce.count)B, counter=\(data.counter), tag=\(data.tag.count)B)"
        case .sessionInfoTag(let tag)?:
            return "sessionInfoTag(tag=\(tag.tag.count)B)"
        case .hmacPersonalizedData(let data)?:
            return "hmacPersonalized(epoch=\(data.epoch.count)B, counter=\(data.counter), tag=\(data.tag.count)B)"
        case .aesGcmResponseData(let data)?:
            return "aesGcmResponse(nonce=\(data.nonce.count)B, counter=\(data.counter), tag=\(data.tag.count)B)"
        case nil:
            return "none"
        }
    }

    private func destinationSummary(_ destination: UniversalMessage_Destination) -> String {
        switch destination.subDestination {
        case .domain(let domain)?:
            return "domain(\(domain.rawValue))"
        case .routingAddress(let address)?:
            return "address(\(address.count)B)"
        case nil:
            return "none"
        }
    }
}
