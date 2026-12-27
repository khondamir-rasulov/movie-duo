import Foundation
import IOBluetooth

struct PairedHeadset: Identifiable, Equatable {
    let id: String
    let name: String
}

/// Headsets this Mac knows but isn't connected to.
enum PairedHeadsets {
    private static let audioMajorClass: BluetoothDeviceClassMajor = 4

    static func all() -> [PairedHeadset] { paired { _ in true } }

    static func disconnected() -> [PairedHeadset] { paired { !$0.isConnected() } }

    private static func paired(where matches: (IOBluetoothDevice) -> Bool) -> [PairedHeadset] {
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return devices.filter { $0.deviceClassMajor == audioMajorClass && matches($0) }
            .map { PairedHeadset(id: ($0.addressString ?? "").lowercased(), name: $0.nameOrAddress ?? "Headphones") }
            .sorted { $0.name < $1.name }
    }

    /// Blocks for several seconds when the headset is out of reach, so it runs off the main thread.
    static func connect(_ headset: PairedHeadset) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let status = IOBluetoothDevice(addressString: headset.id)?.openConnection()
                continuation.resume(returning: status == kIOReturnSuccess)
            }
        }
    }
}
