import XCTest
@testable import DecentralIA

final class AntennaTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let t: UInt32 = 1_800_000_000
    private var antennas = Antennas()

    override func setUp() { antennas = Antennas() }

    private func hear(_ data: Data) throws {
        switch try FromRadio(data) {
        case .packet(let packet): antennas.hear(packet, now: now)
        case .node(let node): antennas.hear(node, now: now)
        case .myNode(let number): antennas.attach(number)
        default: XCTFail("Not something a radio says about antennas")
        }
    }

    func testARadiosOwnListSaysWhereButNotHowExact() throws {
        try hear(Sample.myNode(1))
        try hear(Sample.node(2, "Attic", at: (41.6, -93.6), heard: t - 100, role: 2, byHand: true, viaInternet: true))
        try hear(Sample.node(1, "Zed", at: (41.5, -93.5)))
        try hear(Sample.node(3, "No location"))
        let all = antennas.all
        XCTAssertEqual(all.map(\.title), ["Zed", "Attic"], "Yours is first")
        XCTAssertFalse(all[1].isExact)
        XCTAssertEqual(all[1].accuracy, "It doesn't say how exact this is")
        XCTAssertEqual(all[1].age(at: now), "Location from 2 minutes ago")
        XCTAssertTrue(all[1].isRelay && all[1].viaInternet && all[1].position.isSetByHand)
        XCTAssertEqual(all[0].age(at: now), "Location age unknown")
        XCTAssertTrue(all[0].isOld(at: now))
    }

    func testAPacketSaysHowExactAndTheListDoesntTakeThatBack() throws {
        try hear(Sample.position(2, 41.6, -93.6, at: t - 50, bits: 13))
        XCTAssertEqual(antennas.all[0].title, "Radio !00000002")
        XCTAssertEqual(antennas.all[0].accuracy, "Approximate, within about 1.81 mi")
        XCTAssertLessThan(antennas.all[0].zoom, 12)
        try hear(Sample.node(2, "Porch", at: (41.6, -93.6), heard: t - 50))
        XCTAssertEqual(antennas.all[0].title, "Porch")
        XCTAssertEqual(antennas.all[0].position.precisionBits, 13)
        try hear(Sample.position(2, 41.7, -93.7, at: t - 10))
        XCTAssertTrue(antennas.all[0].isExact)
        try hear(Sample.position(2, 41.8, -93.8, at: t - 400))
        XCTAssertEqual(antennas.all[0].coordinate.latitude, 41.7, accuracy: 1e-6, "An older one that arrives late doesn't win")
        try hear(Sample.node(2, "Porch", at: (41.9, -93.9), heard: t - 5))
        XCTAssertFalse(antennas.all[0].isExact, "It moved, and the list doesn't say how exact that is")
    }

    func testARougherCopyOfYourOwnLocationIsIgnored() throws {
        try hear(Sample.myNode(1))
        try hear(Sample.node(1, "Me", at: (41.61234, -93.61234), heard: t - 60))
        try hear(Sample.position(1, 41.6, -93.6, at: t - 5, bits: 13))
        XCTAssertEqual(antennas.all[0].coordinate.latitude, 41.61234, accuracy: 1e-6)
        try hear(Sample.position(1, 41.62, -93.62, at: t - 5))
        XCTAssertTrue(antennas.all[0].isExact)
    }

    func testAnotherRadioStartsOver() throws {
        try hear(Sample.myNode(1))
        try hear(Sample.node(2, "Attic", at: (41.6, -93.6), heard: t))
        try hear(Sample.myNode(1))
        XCTAssertEqual(antennas.all.count, 1, "The same one reconnecting keeps what's known")
        try hear(Sample.myNode(9))
        XCTAssertTrue(antennas.all.isEmpty)
    }

    func testWrongClocksAndNoPlace() throws {
        try hear(Sample.node(2, "Future", at: (41.6, -93.6), heard: t + 5000))
        XCTAssertNil(antennas.all[0].placed)
        try hear(Sample.node(3, "Zero", at: (0, 0), heard: t))
        XCTAssertEqual(antennas.all.count, 1)
        XCTAssertEqual(Antenna.ago(now.addingTimeInterval(-5 * 86400), now), "5 days ago")
        XCTAssertEqual(Antenna.ago(now.addingTimeInterval(60), now), "just now")
    }
}
