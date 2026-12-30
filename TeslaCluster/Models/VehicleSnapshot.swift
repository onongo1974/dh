import Foundation

enum Gear: String, CaseIterable, Equatable {
    case p = "P"
    case r = "R"
    case n = "N"
    case d = "D"
    case unknown = "–"
}

struct TirePressures: Equatable {
    var frontLeft: Double?
    var frontRight: Double?
    var rearLeft: Double?
    var rearRight: Double?
}

/// A single UI-friendly reading of the vehicle at one point in time.
/// Used both for live BLE data and for the in-app demo drive.
struct VehicleSnapshot: Equatable {
    var speedKph: Double = 0
    var gear: Gear = .unknown
    /// Positive = driving power (kW), negative = regenerative braking (kW).
    var powerKw: Double = 0

    var batteryPercent: Double = 0
    var rangeKm: Double = 0

    var tiresPSI = TirePressures()

    var doorDriverFront = false
    var doorPassengerFront = false
    var doorDriverRear = false
    var doorPassengerRear = false
    var trunkOpen = false
    var frunkOpen = false
    var chargePortOpen = false

    /// nil = unknown (vehicle did not report lock state).
    var locked: Bool?

    var climateOn = false
    var interiorTempC: Double?
    var exteriorTempC: Double?

    var isCharging = false
    var chargePowerKw: Double?

    var updatedAt = Date()

    /// True when at least one door, trunk, frunk or the charge port is open.
    var anyClosureOpen: Bool {
        doorDriverFront || doorPassengerFront || doorDriverRear || doorPassengerRear ||
        trunkOpen || frunkOpen
    }

    var hasAnyTireReading: Bool {
        tiresPSI.frontLeft != nil || tiresPSI.frontRight != nil ||
        tiresPSI.rearLeft != nil || tiresPSI.rearRight != nil
    }
}
