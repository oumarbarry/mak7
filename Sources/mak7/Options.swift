struct Options: Equatable {
    enum Target: String { case cpu, memory, gpu, power }

    static let version = "0.1"

    var target = Target.cpu
    var seconds = 60
    var injectError = false

    static let usage = """
        Usage: mak7 [cpu|memory|gpu|power] [duration] [--inject-error]
               mak7 skill [install|remove]

          cpu             Check calculations on every core (default)
          memory          Fill free memory with known values and read them back
          gpu             Check calculations on the graphics chip
          power           Processor and graphics chip together: the most heat and power
          duration        90, 90s, 10m or 1h (default: 60s)
          --inject-error  Corrupt one bit on purpose, to see an error being caught
          --help          Show this text

          skill           Print the guide that tells AI assistants how to use Mak 7
          skill install   Let your AI assistants run the tests when you ask
          skill remove    Undo that

        Exit code: 0 when no error was found, 1 when there was one, 2 when the test
        could not start.
        """

    init() {}

    /// Nil when the arguments make no sense.
    init?(_ arguments: [String]) {
        for argument in arguments {
            if argument == "--inject-error" {
                injectError = true
            } else if let target = Target(rawValue: argument) {
                self.target = target
            } else if let seconds = Self.seconds(argument) {
                self.seconds = seconds
            } else {
                return nil
            }
        }
    }

    private static func seconds(_ text: String) -> Int? {
        let units: [Character: Int] = ["s": 1, "m": 60, "h": 3600]
        let unit = text.last.flatMap { units[$0] }
        guard let number = Int(unit == nil ? text : String(text.dropLast())), number > 0 else { return nil }
        let (total, overflow) = number.multipliedReportingOverflow(by: unit ?? 1)
        return overflow ? nil : total
    }
}
