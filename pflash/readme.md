# PFLASH v0.3

AI generated CP/M firmware updater for the PICO9918 and PICO9918 PRO.

No warranty. Use at your own risk. That being said, you can fix any bad software flash using the USB update method.

This is a third party tool, so don't ask visrealm for support.

![PFLASH v0.3 on a PICO9918 PRO, ready to update](pflash.png)

## How to use it

1. Download a .uf2 firmware file from https://github.com/visrealm/pico9918/ and rename it to something short like 130.uf2 for easy typing.
2. Copy it and pflash.com to a CP/M drive.
3. Run `PFLASH` on its own to see which video chip you have and its version.
4. Run `PFLASH 130.UF2`. It checks the whole file, shows the firmware version in it and asks before it changes anything.
5. Press Y. It stops for some seconds while the old firmware is erased, then counts up the blocks.
6. When it says SUCCESS, turn the computer off and on to start the new firmware.

**Don't turn the computer off during the update.** If there's an error, it offers to try again and says if the old firmware is still there. If it can't be fixed that way, update by USB.

| Option | |
| --- | --- |
| `/Pxx` | VDP data port in hex, for example `/P98`. A0 (NABU PC) if not given. The control port is the next one up. |
| `/S` | Quicker: checks only the first part of the file. A damaged file may then only be found after the old firmware is erased. |

## What you need

- Firmware v1.0.1 or newer already on the card. Software updating was added in that version, so anything older needs a USB update first.
- For the PRO, a .uf2 file of v1.1.0 or newer. Older ones have no firmware for the PRO.
- A Z80 computer with CP/M. It was made for the NABU PC, but with `/Pxx` it should work on others.

An F18A is recognised and its version shown, but it can't be updated with this tool.

## What's new in v0.3

- Works with the PICO9918 PRO. A .uf2 file has the firmware for both boards, and v0.2 always sent the one for the original, which the PRO refused.
- Shows the video chip, board version and firmware version, and the version in the .uf2 file.
- The screen stays on and shows the progress, in 40 and 80 columns, instead of going blank and then green or red.
- Checks every block of the file before erasing anything, so a cut off or damaged file is refused.
- You can try again after an error, and it no longer waits forever if the card doesn't answer.
- The VDP port is now an option instead of a question.

## Tested

- NABU PC with a PICO9918 PRO and Cloud CP/M: updated from v1.3.0 to v2.0.0 alpha 2.
- The original PICO9918 has only been tested in simulation with v0.3, with firmware v1.0.1 to v2.0.0 alpha 2.

## Building

Assemble with [sjasmplus](https://github.com/z00m128/sjasmplus):

```
sjasmplus pflash.asm --raw=pflash.com
```
