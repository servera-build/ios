import Foundation
import Testing
@testable import Servera

/// What takes a server's memory, processor and disk, as the dashboard lists it (web/src/features/nodes/contents.test.ts), and
/// what an older installation says of it.
@MainActor
struct ServerTakersTests {
    private func read<T: Decodable>(_ json: String) throws -> T { try APIClient.jsonDecoder.decode(T.self, from: Data(json.utf8)) }
    private let gb = 1_073_741_824

    private func node(online: Bool = true) throws -> ServerNode {
        try read(#"{"id":"\#(UUID())","name":"fsn1","status":"online","schedulable":true,"online":\#(online),"capacity":{"cpus":4,"cpuPercent":50,"memoryBytes":\#(8 * gb),"memoryUsed":\#(4 * gb),"diskBytes":\#(100 * gb),"diskFree":\#(40 * gb)}}"#)
    }

    private func contents(_ more: String) throws -> ServerContents {
        let of = #""projectId":"\#(UUID())","projectName":"shop","environmentId":"\#(UUID())","environmentName":"production""#, id = UUID()
        return try read(#"{"reported":true,"services":[{"serviceId":"\#(id)","serviceName":"db","serviceKind":"database",\#(of),"containers":1,"healthy":1,"state":"healthy","cpuPercent":50,"memoryBytes":\#(gb),"diskBytes":\#(2 * gb),"restarts":0}],"volumes":[{"id":"\#(UUID())","name":"data","mountPath":"/data","usedBytes":\#(5 * gb),\#(of),"serviceId":"\#(id)","serviceName":"db"}],\#(more)}"#)
    }

    @Test func everyContainerByName() throws {
        let c = try contents(#""others":[{"name":"build-1","cpuPercent":1,"memoryBytes":1}],"containers":[{"name":"servera-db","cpuPercent":25,"memoryBytes":\#(2 * gb),"diskBytes":4096},{"name":"build-1","cpuPercent":1,"memoryBytes":1,"diskBytes":0}]"#)
        let memory = try ServerTaker.of(node(), c, .memory)
        #expect(memory.map(\.name) == ["servera-db", "db", "build-1", "Outside containers"])
        #expect(memory.last?.amount == Double(gb) - 1)
        let cpu = try ServerTaker.of(node(), c, .cpu)
        #expect(cpu.map(\.name) == ["db", "servera-db", "build-1", "Outside containers"])
        #expect(abs((cpu.last?.amount ?? 0) - 1.24) < 0.001)
        // Of a server that is away only the names are known.
        #expect(try ServerTaker.of(node(online: false), c, .memory).map(\.name) == ["db"])
    }

    @Test func whatTakesTheDisk() throws {
        let c = try contents(#""others":[],"containers":[{"name":"servera-db","diskBytes":4096},{"name":"edge","diskBytes":\#(gb)}],"disk":{"images":\#(20 * gb),"buildCache":0,"system":\#(3 * gb),"otherVolumes":\#(gb / 2)}"#)
        let list = try ServerTaker.of(node(), c, .disk)
        // The build cache is empty, and four kilobytes are not worth a row.
        #expect(list.map(\.name) == ["Images", "db", "Servera’s own data", "db", "edge", "Volumes of other software", "Everything else"])
        #expect(list.map(\.of) == [nil, "shop", nil, "shop · outside volumes", "outside volumes", nil, nil])
        #expect(list.first?.id == ServerTaker.images)
        #expect(list.last?.amount == 60 * Double(gb) - 31.5 * Double(gb))
        #expect(Set(list.map(\.id)).count == list.count)
    }

    @Test func whatThereIsToFree() throws {
        func disk(_ freeable: String) throws -> ServerContents? {
            try contents(#""others":[],"disk":{"images":1,"buildCache":0,"system":0,"otherVolumes":0\#(freeable)}"#)
        }
        #expect(try disk(#","freeable":\#(13 * gb)"#).offer == "Free Up \(Format.bytes(13 * Double(gb)))")
        #expect(try disk(#","freeable":0"#).offer == nil)
        #expect(try disk(#","freeable":0"#).standing == "Free Up Space")
        // A server that does not say has the button as before; before it was read there is none that goes away again.
        #expect(try disk("").offer == "Free Up Space")
        #expect(ServerContents?.none.offer == nil && ServerContents?.none.standing == "Free Up Space")
    }

    @Test func anOlderInstallation() throws {
        let c = try contents(#""others":[{"name":"build-1","cpuPercent":100,"memoryBytes":\#(gb / 2)}]"#)
        #expect(try ServerTaker.of(node(), c, .memory).map(\.name) == ["db", "Builds and jobs"])
        #expect(try ServerTaker.of(node(), c, .disk).map(\.name) == ["db", "db", "Everything else"])
    }
}
