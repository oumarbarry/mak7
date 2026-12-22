import Foundation

/// Lets AI assistants run the tests when someone asks for one in plain words.
///
/// The installed file is only a pointer to `mak7 skill`, which prints the real
/// guide. So the guide always matches the installed version.
enum AgentSkill {
    struct NotOurs: LocalizedError {
        let path: String
        var errorDescription: String? { "Another skill already exists at \(path). Mak 7 left it alone." }
    }

    static let home = FileManager.default.homeDirectoryForCurrentUser
    static var program: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    private static let marker = "<!-- Installed by Mak 7. Remove it with \"mak7 skill remove\". -->"

    /// `.agents` is the folder many assistants share. Claude only reads its own.
    private static func folders(_ home: URL) -> [URL] {
        var parents = [home.appending(path: ".agents")]
        let claude = home.appending(path: ".claude")
        if FileManager.default.fileExists(atPath: claude.path) { parents.append(claude) }
        return parents.map { $0.appending(path: "skills/mak7") }
    }

    private static func isOurs(_ folder: URL) -> Bool {
        (try? String(contentsOf: folder.appending(path: "SKILL.md"), encoding: .utf8))?.contains(marker) ?? false
    }

    static func isInstalled(in home: URL = home) -> Bool { folders(home).contains(where: isOurs) }

    /// Returns the files written. Writes none if one of the places is taken.
    @discardableResult
    static func install(in home: URL = home, program: String = program) throws -> [String] {
        let folders = folders(home)
        for folder in folders where FileManager.default.fileExists(atPath: folder.path) && !isOurs(folder) {
            throw NotOurs(path: folder.path)
        }
        return try folders.map { folder in
            let file = folder.appending(path: "SKILL.md")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try stub(program).write(to: file, atomically: true, encoding: .utf8)
            return file.path
        }
    }

    static func remove(in home: URL = home) throws {
        for folder in folders(home) where isOurs(folder) {
            try FileManager.default.removeItem(at: folder.appending(path: "SKILL.md"))
            // Fails, on purpose, when someone added their own files next to ours.
            rmdir(folder.path)
        }
    }

    private static func quoted(_ path: String) -> String { "'" + path.replacing("'", with: "'\\''") + "'" }

    private static func stub(_ program: String) -> String {
        """
        ---
        name: mak7
        description: Run a stress or stability test on this Mac with Mak 7, for the processor, memory, graphics chip, or processor and graphics together. Use when someone asks to stress test their Mac, see how it handles load or heat, check whether it slows down, or find out if its hardware is faulty.
        ---
        \(marker)

        Run this and follow the guide it prints. It matches the installed version.

        ```bash
        \(quoted(program)) skill
        ```

        If the file is missing, the app was moved: ask the person to open Mak 7 once, which updates this path.

        """
    }

    static func guide(program: String = program) -> String {
        let mak7 = quoted(program)
        return """
            # Mak 7

            Loads one part of this Mac with work whose exact result is known, and counts wrong results.

            ## Run a test

            ```bash
            \(mak7) cpu 60 | grep -v errors
            \(mak7) memory 60 | grep -v errors
            \(mak7) gpu 60 | grep -v errors
            \(mak7) power 60 | grep -v errors
            ```

            - `grep -v errors` hides the line printed every second. The first line says what is tested.
            - Duration: any number of seconds, or 10m, 1h. Do what the person asks. If they gave none, use 60 for a first look and 10m for a real answer. Below 10 seconds there is no speed result.
            - For anything above 90 seconds, run it in the background with its output in a file, then read the file. Follow the progress there.
            - One test at a time. Two at once spoil each other's results.
            - If they did not say which part, run cpu, then memory, then gpu. Add power, the processor and graphics chip together, when they ask about heat, power, the charger or the battery, or for the hardest test.
            - Before starting, say how long it will take, and that the Mac will get hot and may feel slow.
            - To stop early, send the process an interrupt (kill -INT).

            ## Read the result

            At the end comes a full report: the verdict and what it means, the Mac, the macOS version, the results, then a table minute by minute. The last line repeats the verdict: PASS, FAIL, or STOPPED when it was interrupted. If the person wants to keep or send the result, give them the report as it is.

            - **wrong** above 0: the Mac returned false results. This is serious. Repeat the test to confirm. Run cpu too, since a faulty processor also makes the other tests fail.
            - **Speed at the end**: a drop means the Mac slowed down, usually to cool itself. Some slowdown is normal, above all without a fan.
            - **Hottest core**: the hottest single sensor. Up to about 115°C under full load was seen on a healthy M3 Pro, so heat alone is not a fault: macOS slows the chip down to protect it. Other tools often show an average, which is lower.
            - **Note: other apps were busy**: leave the speed out of your answer, or say it could not be measured. The other results still count. Suggest closing heavy apps, which Activity Monitor lists, and trying again.
            - The memory test covers only part of the memory, stated on the first line.

            PASS means no error appeared during that time. It does not prove the Mac is faultless, so do not say that it does.

            """
    }
}
