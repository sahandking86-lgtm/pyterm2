import Foundation
import Network
import CoreBluetooth
import AVFoundation

/// Reports whether Wi-Fi is connected or Bluetooth is on/unknown.
final class NetGuard: NSObject, CBCentralManagerDelegate {
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var wifi = true            // assume ON until the first update arrives
    private var btState: CBManagerState = .unknown
    private var central: CBCentralManager?

    override init() {
        super.init()
        monitor.pathUpdateHandler = { [weak self] path in
            self?.wifi = (path.status == .satisfied)
        }
        monitor.start(queue: DispatchQueue(label: "netguard"))
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) { btState = c.state }

    private var btAudio: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }

    /// true = must NOT let the user past the calculator
    var blocked: Bool {
        if wifi { return true }
        switch btState {
        case .poweredOff, .unsupported: break
        default: return true           // on, unknown, unauthorized, resetting
        }
        return btAudio
    }
}
