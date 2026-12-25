# VIC-20 inside FPGA

Emulation of the **Commodore VIC-20** home computer (1980, NTSC version) on a
Digilent **Basys 3** board (AMD Artix-7 XC7A35T). Developer: **D. Laurens**.

## The project

The VIC-20 is built around a **6502** processor, the **MOS 6560 VIC**, which
makes both the picture and the sound, and two **6522 VIA** port chips. The
machine is entirely described in VHDL and runs on a single FPGA board: the
6502, the VIC, the two VIAs, 32 KB of RAM, the BASIC and KERNAL ROMs, the
keyboard matrix fed by a PS/2 keyboard, the joystick, the sound and a serial
link that replaces both the cartridge port and the tape recorder. The VIC and
the VIA are VHDL cores written by the author; the VIC produces a
**VGA 640 x 480 at 60 Hz** picture.

The bitstream contains the BASIC V2 and KERNAL ROMs and has been checked on the
Basys 3 board. Cartridges and programs in `.prg` format are loaded from the PC
with **K7TapeRecorder**.

> **ROMs not included.** The BASIC, KERNAL and character ROMs of the VIC-20 are
> **not distributed** in this repository. The project cannot be rebuilt
> without them. See [ROMs not included](#roms-not-included) below.

## Documentation

The video controller is described in detail (VGA scan, raster, CPU rate,
position and size of the screen, memory reads, sequencer, colors, registers,
verification, differences from the 6560) on the documentation website:
https://orpigame.github.io/VIC20-inside-FPGA/ (folder `docs/`).

## Repository content

```
VIC20/
  sources/
    Top_Level.vhd          Top level of the VIC-20: CPU clock, connections
    AddressDecoder.vhd     Memory map, write enables, data multiplexer
    ClockGen.vhd           Clock generation (MMCM): 100 MHz -> 50 MHz
    HighMem.vhd            ROMs and 8 KB cartridge area, $8000-$FFFF
    RAM.VHD                32 KB RAM, $0000-$7FFF
    ColorRAM.vhd           1 K x 4 bits color RAM
    uart.mem               UART routines laid over the KERNAL
    uart.asm, asm_uart.py  Assembly source of uart.mem and its assembler
  CmodA7_Master.xdc        Pin and timing constraints for the Basys 3
  SIMU/                    Test benches: machine, VIC, VIA, UART
VHDL core/
  CPU6502/                 6502 processor (r6502_tc core, see below)
  VIC6560/                 MOS 6560: VDU (picture), VIC_Sound (sound)
  VIA6522/                 VIA 6522
  PS2/                     PS/2 keyboard interface and VIC-20 keyboard matrix
  UART/                    Serial link
  define.vhd               Common constants
bitstream/
  VIC20.bit                Ready-to-load bitstream for the Basys 3
tools/
  K7TapeRecorder/          Loading tool for Windows (K7TapeRecorder.exe)
docs/
  index.html, figures/     Documentation of the VDU (GitHub Pages)
  images/                  Pictures of this presentation
```

## Features

* **6502 CPU** at 1.0156 MHz on average, exactly 65 cycles per VIC line
  (1.0227 MHz on the real machine).
* **MOS 6560 VIC, picture**: movable and resizable screen, 8 x 8 and 8 x 16
  characters, high resolution and multicolor cell by cell, 16 colors, readable
  raster. Each VIC dot becomes 3 x 2 VGA pixels, which keeps the proportions of
  an NTSC television.
* **MOS 6560 VIC, sound**: three voices, noise and volume, on one pin for a
  buzzer.
* **Memory**: 32 KB of RAM at $0000-$7FFF (28159 bytes free in BASIC) and an
  8 KB cartridge area at $A000-$BFFF. The expansion RAM can be hidden at reset.
* **Two VIA 6522**, with timers, handshake and shift register.
* **PS/2 keyboard** translated into the VIC-20 matrix (AZERTY layout), with the
  joystick on the numeric keypad.
* **Cartridge loader** at reset, and `LOAD`, `VERIFY` and `SAVE` over the USB
  serial link.

Not emulated: interlace, light pen, paddles, disk drive and serial IEC bus.

## Using the VIC-20

**Reset** is the centre push button (BTNC) of the board.

![What the Reset button does](docs/images/start_modes.png)

### Cartridge game: F1 + Reset

1. Open the game in K7TapeRecorder. The window shows *F1 + Reset* and the name.
2. Hold **F1** for about one second, press and release **Reset** without
   releasing F1.
3. Wait for the **blue screen**, then release F1.
4. Click **Next file**. The screen alternates blue and cyan during the transfer,
   then the game starts by itself. A red screen means a transmission error.

Never send before the blue screen: the first byte would be lost. A 16 KB game
is made of two files, such as `name-6000.prg` and `name-a000.prg`: the tool adds
the second one by itself when both are in the same folder.

**Reset** alone starts the same game again. To remove the cartridge: F1 + Reset,
then Reset alone at the blue screen.

### Unexpanded VIC-20: F3 + Reset

Some programs expect the screen at $1E00, as on a VIC-20 without memory
expansion, and are unreadable otherwise. **F3 + Reset** hides the expansion RAM
(3583 bytes free). A cartridge already loaded with F1 stays in place. Do not use
F3 with a 16 KB game: its first half is in the expansion RAM.

### LOAD and SAVE

* **LOAD**: open the program in K7TapeRecorder, type `LOAD`, click **Next file**,
  then type `RUN` for a BASIC program, or `SYS` and the start address for machine
  code.
* **SAVE**: on the PC first, **File > Save** with the filter *VIC20 Files*; then
  type `SAVE"NAME"` within 100 seconds. `VERIFY` checks the file.
* **Esc + Page Up** (STOP + RESTORE) returns to BASIC.

## Target board: Digilent Basys 3

| Item | Characteristics |
|---|---|
| FPGA | AMD (Xilinx) **Artix-7 XC7A35T-1CPG236C** |
| Resources | 33,280 logic cells, 1,800 Kb of block RAM (50 x 36 Kb BRAM), 90 DSP slices, 5 clock management tiles |
| Board clock | 100 MHz oscillator (pin W5) |
| Internal clocks | 50 MHz system clock (MMCM); 25 MHz pixel enable; 1.0156 MHz for the CPU |
| Resources used | 2,648 LUTs (13 %), 1,032 registers, 16.5 BRAM tiles (33 %), 1 MMCM |
| Power and programming | Micro-USB port, which also provides the serial link with the PC |
| Development tool | AMD Vivado 2024.1 |

The constraints file keeps the name `CmodA7_Master.xdc`, but its pins are
those of the **Basys 3**.

## Connectors used

![Basys 3 board and VIC-20 connections](docs/images/basys3_connections.png)

*Schematic view of the board (not to scale) with the buzzer, the PS/2 module,
the VGA monitor, the PC link and the reset button.*

### Summary

| Connector | Board pin | FPGA pin | Signal | Function |
|---|---|---|---|---|
| Pmod **JC** | JC1 | K17 | `Ps2_Data` | PS/2 keyboard data |
| Pmod **JC** | JC3 | N17 | `Ps2_Clk` | PS/2 keyboard clock |
| Pmod **JC** | JC5 / JC6 | — | GND / VCC 3.3 V | PS/2 module supply |
| Pmod **JA** | JA1 | J1 | `Tone` | Passive buzzer |
| Pmod **JA** | JA5 or JA11 | — | GND | Buzzer ground |
| **BTNC** push button (centre) | — | U18 | `Reset` | Reset |
| **VGA** | — | see below | `rgb`, `VGA_HSYNC_n`, `VGA_VSYNC_n` | Monitor |
| **Micro-USB** (USB-UART bridge) | — | A18 / B18 | `TX` / `RX` | Loading from the PC |
| Clock | — | W5 | `Clk` | 100 MHz |

On the Basys 3 Pmod connectors, pins 1 to 6 form one row and pins 7 to 12 the
other; in each row, pin 5 (or 11) is ground and pin 6 (or 12) is 3.3 V.

### PS/2 keyboard and joystick (Pmod JC)

The keyboard is connected through a **PS/2 Pmod module** plugged into pins
**JC1 to JC6**. The keys are decoded for a French **AZERTY** keyboard: letters
and digits are at their place, digits without Shift. The shifted symbols are
those of the VIC-20 (Shift + 2 gives ").

![Keyboard](docs/images/keyboard.png)

| VIC-20 key | PC key (AZERTY) |
|---|---|
| RUN/STOP | Esc |
| RESTORE | Page Up |
| CLR/HOME, INST/DEL | Home, Backspace |
| CTRL, Commodore key | Ctrl, Alt |
| Joystick | Numeric keypad: 8, 2, 4, 6 and **0** to fire |

The decoder keeps one normal key at a time, besides Shift, Ctrl and Alt. The
joystick directions and the fire button can be held together.

### VGA output

The picture is **VGA, 640 x 480 at 60 Hz** (25 MHz pixel clock, 31.25 kHz
line rate, negative sync pulses).

| Signal | FPGA pins |
|---|---|
| Red (4 bits, high to low) | N19, J19, H19, G19 |
| Green (4 bits, high to low) | D17, G17, H17, J17 |
| Blue (4 bits, high to low) | J18, K18, L18, N18 |
| Horizontal sync | P19 |
| Vertical sync | R19 |

## Loading software: K7TapeRecorder

**K7TapeRecorder** is a Windows application written by D. Laurens (in Delphi).
The executable is in [`tools/K7TapeRecorder/K7TapeRecorder.exe`](tools/K7TapeRecorder/).
For the VIC-20, it reads and writes **`.prg`** files (file type *VIC20 Files* in
the open dialog). The version of this repository is the first one that knows the
VIC-20: older ones do not work with it.

![K7TapeRecorder window](docs/images/k7taperecorder.png)

*The K7TapeRecorder window, here with a tape of another machine of the project.*

Select the serial port of the board in the **Port COM** menu, open a file with
**File > Open**, then click **Next file** to send it.

Each byte is sent only when the machine asks for it with `$AA`, so no byte is
lost. Serial settings: **115,200 baud, 8 data bits, no parity, 2 stop bits**.

### Serial port setting on the PC: latency timer

The USB-UART bridge of the Basys 3 (FTDI) only forwards the received data after
a delay, the **latency timer**, which is 16 ms by default. Every byte pays this
delay and the transfer becomes very slow. Set it to **1 ms**:

1. Open the **Device Manager**, then **Ports (COM & LPT)**.
2. Open the properties of the **USB Serial Port (COMx)** of the board.
3. In **Port Settings**, click **Advanced...**.
4. In **BM Options**, set **Latency Timer (msec)** to **1**, then confirm.

## ROMs not included

The following files contain copyrighted ROM contents. They are **not
distributed** and are ignored by Git (`.gitignore`). To rebuild the project,
put them in `VIC20/sources/`. They are text files: one byte in hexadecimal per
line, without address.

| File | Bytes | Content |
|---|---|---|
| `basic.mem` | 8192 | BASIC V2 ROM, 901486-01, $C000-$DFFF |
| `kernal.mem` | 8192 | KERNAL ROM (NTSC), 901486-06, $E000-$FFFF, not modified |
| `characters.mem` | 4096 | Character generator, 901460-03, $8000-$8FFF |

`uart.mem` holds the cartridge loader and the routines that replace those of the
tape. `HighMem.vhd` lays it over the KERNAL when the memory is initialised. It is
made from `uart.asm`, in the same folder:

```
python VIC20/sources/asm_uart.py
```

## Building

1. Create an AMD Vivado project for the part **xc7a35tcpg236-1**.
2. Add all the VHDL files of `VIC20/sources` and `VHDL core`, `uart.mem` and the
   three ROM files listed above.
3. Add the constraints file `VIC20/CmodA7_Master.xdc`.
4. Set `Top_Level` as the top module, then generate the bitstream.

The test benches of `VIC20/SIMU` whose name starts with `tb_` are in VHDL-2008.

## Using the bitstream

Load `bitstream/VIC20.bit` with the Vivado Hardware Manager, with the VGA
monitor, the PS/2 keyboard and the buzzer connected as described above. After
about two and a half seconds, the time of the memory test, the BASIC shows
`28159 BYTES FREE`.

## Third-party code

`VHDL core/CPU6502/` is the **r6502_tc** 6502 core by Jens Gutschmidt
(OpenCores), distributed under the **GNU General Public License**, version 3 or
later. Its headers and license notices are kept.

## License

Copyright D. Laurens, except the third-party code above, which keeps its own
license. See `LICENSE` (CERN-OHL-S v2).

The other machines of the project are listed in
[FPGA-Emulator](https://github.com/orpigame/FPGA-Emulator).
