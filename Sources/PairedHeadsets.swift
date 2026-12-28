import Foundation
import IOBluetooth

struct PairedHeadset: Identifiable, Equatable {
    let id: String
    let name: String
    /// True for AirPods that moved to another device: they keep a link to the Mac but play nothing from it.
    var isElsewhere = false
}

/// Headsets this Mac knows, whether or not they are connected.
enum PairedHeadsets {
    private static let dropChecks = 30
    private static let audioMajorClass: BluetoothDeviceClassMajor = 4

    static func all() -> [PairedHeadset] { paired { _ in true } }

    /// Everything that isn't among the Mac's own sound outputs, given their lowercase addresses.
    static func missing(from outputs: Set<String>) -> [PairedHeadset] { paired { !outputs.contains(($0.addressString ?? "").lowercased()) } }

    private static func paired(where matches: (IOBluetoothDevice) -> Bool) -> [PairedHeadset] {
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return devices.filter { $0.deviceClassMajor == audioMajorClass && matches($0) }
            .map { PairedHeadset(id: ($0.addressString ?? "").lowercased(), name: $0.nameOrAddress ?? "Headphones", isElsewhere: $0.isConnected()) }
            .sorted { $0.name < $1.name }
    }

    /// Blocks for several seconds when the headset is out of reach, so it runs off the main thread.
    /// `takesOver` also drops a link that is already there, which is how AirPods come back from an iPhone.
    static func connect(_ headset: PairedHeadset, takesOver: Bool = false) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let device = IOBluetoothDevice(addressString: headset.id)
                if takesOver, device?.isConnected() == true {
                    device?.closeConnection()
                    for _ in 0..<dropChecks where device?.isConnected() == true { Thread.sleep(forTimeInterval: 0.1) }
                    Thread.sleep(forTimeInterval: 1) // connecting again at once is refused
                }
                let status = device?.openConnection()
                continuation.resume(returning: status == kIOReturnSuccess)
            }
        }
    }
}
