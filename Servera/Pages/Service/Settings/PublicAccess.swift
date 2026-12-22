import SwiftUI

/// Whether a database is reached from outside: a port of its own on the internet, and what it asks of clients.
struct PublicAccess: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(ServiceAddresses.self) private var addresses
    @State private var closing = false

    var body: some View {
        if let failure = addresses.portsFailure {
            SettingRow("Public access", note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await addresses.loadPorts() } }
        } else if let ports = addresses.ports {
            let port = ports.first
            SwitchControlRow(title: "Public access", hint: "A port of its own on the internet, for clients outside Servera. The variables get its address too.", isOn: port != nil) { on in
                if on {
                    addresses.put(try await settings.client.call("POST", "\(settings.path)/tcp-proxies", query: settings.query, body: JSONValue.object([:])) as ServicePort)
                } else { closing = true }
            }
            .anchored("public")
            .confirm("Close \(settings.name) to the Internet?", isPresented: $closing,
                     text: "Clients outside Servera lose access. Services that use the public address keep it until they are deployed again.", action: "Close") {
                guard let port else { return }
                try await settings.client.delete("/tcp-proxies/\(port.id.uuidString)")
                addresses.remove(port.id)
            }
            if let port {
                AddressRow(title: "Public address", address: port.address)
                if port.protocol?.isEmpty == false {
                    let required = port.requireTls == true
                    SwitchControlRow(title: "Require TLS", hint: "Clients have to encrypt their connection, with a certificate for \(port.domain) that they can verify.",
                                     note: required ? nil : "Without it, a client can send its password and data in plain text.", tone: .warning, isOn: required) { on in
                        addresses.put(try await settings.client.call("PATCH", "/tcp-proxies/\(port.id.uuidString)", body: ["requireTls": on]) as ServicePort)
                    }
                }
            }
        } else {
            SettingRow("Public access") { Skeleton(width: 36, height: 12) }
        }
    }
}
