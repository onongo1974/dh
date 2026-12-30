import Foundation

/// Generates a smooth, looping fake drive so the cluster UI can be tested
/// at home without a vehicle. Speed follows a scripted set of gear phases,
/// power is derived from acceleration + road load, and battery drains as
/// distance accumulates.
struct DemoDriveSimulator {
    struct Phase {
        let gear: Gear
        let duration: Double
        let startKph: Double
        let endKph: Double
    }

    // 가속 → 가속 페달을 떼는 감속(회생제동 초록 호) → 재가속 → 강한 회생제동 → 정지 순서.
    // 앱을 켜고 약 7.5초 뒤부터 회생제동(음수 powerKw)이 보이도록 구성했습니다.
    private let phases: [Phase] = [
        Phase(gear: .p, duration: 2.5, startKph: 0, endKph: 0),
        Phase(gear: .d, duration: 5, startKph: 0, endKph: 50),
        Phase(gear: .d, duration: 3, startKph: 50, endKph: 42),   // 페달 오프 회생제동(약 -11 kW)
        Phase(gear: .d, duration: 5, startKph: 42, endKph: 50),
        Phase(gear: .d, duration: 7, startKph: 50, endKph: 98),
        Phase(gear: .d, duration: 8, startKph: 98, endKph: 96),
        Phase(gear: .d, duration: 5, startKph: 96, endKph: 56),   // 강한 회생제동(약 -62 kW)
        Phase(gear: .d, duration: 6, startKph: 56, endKph: 58),
        Phase(gear: .d, duration: 5, startKph: 58, endKph: 0),    // 정지 직전까지 회생제동
        Phase(gear: .p, duration: 4, startKph: 0, endKph: 0),
        Phase(gear: .r, duration: 3, startKph: 0, endKph: 6),
        Phase(gear: .r, duration: 2, startKph: 6, endKph: 0),
        Phase(gear: .n, duration: 2.5, startKph: 0, endKph: 0),
    ]

    private(set) var elapsed: Double = 0
    private(set) var batteryPercent: Double = 78.0

    var locked = true
    var climateOn = false
    var trunkOpen = false
    var frunkOpen = false
    var chargePortOpen = false

    private var totalDuration: Double {
        phases.reduce(0) { $0 + $1.duration }
    }

    private func position(at time: Double) -> (gear: Gear, speedKph: Double) {
        let t = max(0, time.truncatingRemainder(dividingBy: totalDuration))
        var cursor = 0.0
        for phase in phases {
            if t < cursor + phase.duration {
                let local = (t - cursor) / phase.duration
                let speed = phase.startKph + (phase.endKph - phase.startKph) * local
                return (phase.gear, speed)
            }
            cursor += phase.duration
        }
        return (.p, 0)
    }

    mutating func tick(dt: Double) -> VehicleSnapshot {
        let step = max(dt, 0.001)
        let previous = position(at: elapsed).speedKph
        elapsed = (elapsed + step).truncatingRemainder(dividingBy: totalDuration)
        let current = position(at: elapsed)

        let speedKph = current.speedKph
        let speedMps = speedKph / 3.6
        let acceleration = (speedKph - previous) / 3.6 / step

        // ~2,000 kg car: inertial power + rolling/aero load in kW.
        let cruiseLoad = 0.012 * 2000 * 9.81 * speedMps / 1000.0
        let accelPower = 2000 * acceleration * speedMps / 1000.0
        var powerKw = cruiseLoad + accelPower
        if powerKw > 0.5 {
            powerKw /= 0.88 // drivetrain losses
        } else if powerKw < -0.5 {
            powerKw *= 0.70 // regen recovery
        } else {
            powerKw = 0
        }
        // Hold speed on cruise phases slightly above zero.
        if abs(acceleration) < 0.02 && speedKph > 1 {
            powerKw = max(powerKw, 3.0)
        }

        // Battery drain: ~0.17 %/km, and range ~5.0 km per remaining %.
        let kmDriven = speedKph * step / 3600.0
        batteryPercent = max(5.0, batteryPercent - kmDriven * 0.17)

        var s = VehicleSnapshot()
        s.speedKph = speedKph
        s.gear = current.gear
        s.powerKw = powerKw
        s.batteryPercent = batteryPercent
        s.rangeKm = batteryPercent * 5.0
        let wobble = sin(elapsed * 0.7) * 0.10
        s.tiresPSI = TirePressures(
            frontLeft: 42.0 + wobble,
            frontRight: 41.8 - wobble,
            rearLeft: 42.3 + wobble * 0.6,
            rearRight: 42.1 - wobble * 0.6
        )
        s.trunkOpen = trunkOpen
        s.frunkOpen = frunkOpen
        s.chargePortOpen = chargePortOpen
        s.locked = locked
        s.climateOn = climateOn
        s.interiorTempC = climateOn ? 21.5 : 16.5
        s.exteriorTempC = 2.0
        s.isCharging = false
        s.chargePowerKw = nil
        s.updatedAt = Date()
        return s
    }

    mutating func toggleLock() { locked.toggle() }
    mutating func toggleClimate() { climateOn.toggle() }
    mutating func toggleTrunk() { trunkOpen.toggle() }
    mutating func toggleFrunk() { frunkOpen.toggle() }
}
