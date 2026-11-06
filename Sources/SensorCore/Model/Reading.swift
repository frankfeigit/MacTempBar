/// One fan's RPM plus the SMC `F{n}Mn`/`F{n}Mx` limits when available.
/// `rpm == 0` is a valid parked-fan reading on Apple Silicon, not a failure.
public struct FanReading: Codable {
    public let index: Int
    public let rpm: Double
    public let min: Double?
    public let max: Double?

    public init(index: Int, rpm: Double, min: Double?, max: Double?) {
        self.index = index
        self.rpm = rpm
        self.min = min
        self.max = max
    }
}
