import Foundation
import TeslaBLEKeyKit

/// Converts the protobuf-backed `CarServer_VehicleData` coming over BLE
/// into the Swift-native `VehicleSnapshot` the UI renders.
enum VehicleDataMapper {
    private static let milesToKm = 1.609344
    private static let barToPSI = 14.5037738

    static func snapshot(from data: CarServer_VehicleData) -> VehicleSnapshot {
        var s = VehicleSnapshot()
        merge(data, into: &s)
        return s
    }

    /// Merges only the states present in `data` into `s`.
    ///
    /// build-13 requests one category per BLE message (DRIVE / CHARGE / CLIMATE
    /// / CLOSURES / TIRE), so a partial response must never reset the fields
    /// that belong to the other categories.
    static func merge(_ data: CarServer_VehicleData, into s: inout VehicleSnapshot) {
        var changed = false

        // MARK: Drive state (speed, gear, power)
        if data.hasDriveState {
            changed = true
            let drive = data.driveState

            if drive.hasShiftState, let type = drive.shiftState.type {
                switch type {
                case .p: s.gear = .p
                case .r: s.gear = .r
                case .n: s.gear = .n
                case .d: s.gear = .d
                case .invalid, .sna: s.gear = .unknown
                }
            }

            let speedMph: Double
            if drive.optionalSpeedFloat != nil {
                speedMph = Double(drive.speedFloat)
            } else if drive.optionalSpeed != nil {
                speedMph = Double(drive.speed)
            } else {
                speedMph = 0
            }
            s.speedKph = max(0, speedMph * milesToKm)

            if drive.optionalPower != nil {
                s.powerKw = Double(drive.power)
            }
        }

        // MARK: Charge state (battery, range, charging)
        if data.hasChargeState {
            changed = true
            let charge = data.chargeState

            let level = charge.usableBatteryLevel > 0 ? charge.usableBatteryLevel : charge.batteryLevel
            s.batteryPercent = Double(level)

            if charge.optionalBatteryRange != nil {
                s.rangeKm = Double(charge.batteryRange) * milesToKm
            }

            if let charging = charge.chargingState.type {
                switch charging {
                case .charging, .starting:
                    s.isCharging = true
                case .unknown, .disconnected, .noPower, .complete, .stopped, .calibrating:
                    s.isCharging = false
                }
            }

            if charge.optionalChargerPower != nil {
                s.chargePowerKw = Double(charge.chargerPower)
            }

            s.chargePortOpen = charge.optionalChargePortDoorOpen != nil && charge.chargePortDoorOpen
        }

        // MARK: Tire pressure (bar -> PSI)
        if data.hasTirePressureState {
            changed = true
            let tp = data.tirePressureState
            if tp.optionalTpmsPressureFl != nil { s.tiresPSI.frontLeft = Double(tp.tpmsPressureFl) * barToPSI }
            if tp.optionalTpmsPressureFr != nil { s.tiresPSI.frontRight = Double(tp.tpmsPressureFr) * barToPSI }
            if tp.optionalTpmsPressureRl != nil { s.tiresPSI.rearLeft = Double(tp.tpmsPressureRl) * barToPSI }
            if tp.optionalTpmsPressureRr != nil { s.tiresPSI.rearRight = Double(tp.tpmsPressureRr) * barToPSI }
        }

        // MARK: Closures (doors, trunk, frunk, lock)
        if data.hasClosuresState {
            changed = true
            let closures = data.closuresState
            s.doorDriverFront = closures.optionalDoorOpenDriverFront != nil && closures.doorOpenDriverFront
            s.doorPassengerFront = closures.optionalDoorOpenPassengerFront != nil && closures.doorOpenPassengerFront
            s.doorDriverRear = closures.optionalDoorOpenDriverRear != nil && closures.doorOpenDriverRear
            s.doorPassengerRear = closures.optionalDoorOpenPassengerRear != nil && closures.doorOpenPassengerRear
            s.frunkOpen = closures.optionalDoorOpenTrunkFront != nil && closures.doorOpenTrunkFront
            s.trunkOpen = closures.optionalDoorOpenTrunkRear != nil && closures.doorOpenTrunkRear
            if closures.optionalLocked != nil {
                s.locked = closures.locked
            }
        }

        // MARK: Climate
        if data.hasClimateState {
            changed = true
            let climate = data.climateState
            s.climateOn = climate.isClimateOn
            if climate.optionalInsideTempCelsius != nil {
                s.interiorTempC = Double(climate.insideTempCelsius)
            }
            if climate.optionalOutsideTempCelsius != nil {
                s.exteriorTempC = Double(climate.outsideTempCelsius)
            }
        }

        if changed {
            s.updatedAt = Date()
        }
    }
}
