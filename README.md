# Mak 7

Mak for Maki, 7 for Mach 7, seven times the speed of sound. An open source stability test for Macs, written in Swift and inspired by [OCCT](https://www.ocbase.com/).

Four tests so far:

- **cpu**: every core repeats a calculation whose exact result is known. Any wrong result is reported.
- **memory**: free memory is filled with known values, then read back and compared. Each bit is checked as a 0 and as a 1.
- **gpu**: the graphics chip repeats calculations that the processor has already done. Every result must match to the last bit. It covers the calculating part of the chip, not yet the drawing part (textures, 3D).
- **power**: the cpu and gpu tests at once. The most heat and power the Mac can draw, which is when a weak Mac, charger or battery gives up.

Meanwhile Mak 7 shows the chip temperature and whether the Mac is slowing down.

## The app

```
./build-app.sh
open "build/Mak 7.app"
```

Pick a test and a duration, then press Start. Both charts are as long as the whole test.

At the end, Copy Report or Export Report gives the full result as text: the verdict and what it means, the Mac and macOS version, the results, and a table minute by minute. The terminal prints the same report.

## In the terminal

```
swift build -c release
.build/release/mak7 cpu 10m
.build/release/mak7 memory 10m
.build/release/mak7 gpu 10m
.build/release/mak7 power 10m
```

Run the cpu test first: a faulty processor can also make the other two fail. The screen may feel slow during the gpu test.

Needs macOS 15 or later and Xcode. No admin password. So far tested on one Mac, an M3 Pro.

To see what a failure looks like, add `--inject-error`: it corrupts a single bit on purpose.

## With an AI assistant

In the app, choose "Let AI Assistants Use Mak 7…" in the Mak 7 menu, or run `mak7 skill install`. Then ask in plain words: "Stress test my Mac for 10 minutes and tell me how it copes."

This writes a small skill file in `~/.agents/skills`, a folder shared by several assistants (Codex, Gemini CLI, OpenCode and GitHub Copilot read it), and in `~/.claude/skills` if you use Claude. The assistant must be able to run commands on your Mac. `mak7 skill remove` undoes it.

## Reading the result

- **errors**: anything above 0 means a false result came back.
- **memory tested**: the first line says how much. The test takes half of what macOS can free without pushing your apps to the disk, so it never covers everything. Close your apps, or restart the Mac, to cover more.
- **speed**: compared with the first 5 seconds. A lasting drop usually means the Mac slows down to cool itself. Other running apps also change it, and the cpu and memory tests tell you when they took more than 10% of the processor.
- **temperature**: hottest sensor on the processor cores, or on the graphics cores for the gpu test. Apple does not document these sensors, so a macOS update or another chip can change them. The test then shows "no sensor" and still works.

## Tests

```
swift test -c release -Xswiftc -enable-testing
```

## The icon

It is a stress test too: a 7 cut from clear plastic, held at the foot and pushed down on its free end, seen through polarised light. The colours show where it strains. `icon/icon.swift` solves it and draws it.

## Licence

MIT. See `LICENSE`.
