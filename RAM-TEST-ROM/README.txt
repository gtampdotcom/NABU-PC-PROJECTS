NABU PC RAM test boot ROM by GTAMP and Claude

ramtest.bin is a 4K image for a 2732 EPROM. Put it in place of the IPL ROM
(U53 on the NABU's board) and power on. No network, keyboard or disks needed
for the test; with a keyboard and a network adapter it can also boot the NABU
as its own ROM does, so it can stay in.

What it shows
  The NABU's 64K is eight 64Kx1 DRAM chips, one per data bit. The screen has
  a column per bit, D0 to D7, and a row per test:

    00/FF     March C- with 00 / FF: stuck bits, transitions, coupling
    55/AA     March C- with 55 / AA: neighbouring bits in each byte
    ADDRESS   every byte holds its own address (lo xor hi): address lines,
              row / column decoding inside a chip
    REFRESH   write, wait about 2 seconds, read: refresh and leaky cells
    LOW 4K    the RAM under this ROM (0000-0FFF), tested from a copy of the
              test in RAM with the ROM switched off. Only when everything
              else passed, as a bad chip would corrupt that copy.
    ALL       every bit that has failed in any pass so far

  OK = the bit passed, BAD = it failed: BAD under D3 means the chip for data
  bit 3 (or its socket, or that data line). LAST FAIL is the first failure of
  the latest failing test: the address, and which bits were wrong there (hex).
  The bottom status line keeps the verdict; NOW: shows the test running.
  It loops for ever (about 15 seconds a pass), so leave it running to catch
  faults that come and go as the board warms up. The three front LEDs light
  once anything has failed.

Which chip is which
  From the board schematic (NABU-01, motherboard revision 01, in Rudy's
  Retro Intelligence "NABU PC Diagnostics and Repair Manual" v1.8.2):

    bit   D0   D1   D2   D3   D4   D5   D6   D7
    chip  U49  U48  U47  U46  U45  U44  U43  U42     (HM4864P, 64Kx1)

  The screen shows both rows over the columns, so BAD under U46 means:
  replace U46 (or check its socket, or data line D3). Several or all bits
  bad at once, mostly on the ADDRESS row, points at what the chips share:
  the address multiplexers U51 / U52 (74LS157), the 33 ohm resistor pack
  U50 on the RAM address lines, or the RAS / CAS timing. On another board
  revision, check the schematic and change the CHIP line in ramtest.z80
  (4 characters a column), then rebuild.

Keys (the bottom line of the screen)
  Hold the key down for a few seconds: the keys are read between test steps,
  and the keyboard's own status byte (every 3.7 s) can push out a single
  press. Until a key is chosen nothing but the test uses RAM, so it all works
  with bad RAM.

    B   boot from the HCCA, as the NABU's own ROM: segment 000001 from the
        network adapter (real, the NABU Internet Adapter, or MAME's) to 140D,
        started at 140F with this ROM switched off. Before it uses any RAM
        it checks 1000-10FF (its stack and packet buffer) and stops with
        "CAN'T, THE RAM AT 1000 IS BAD" if that is bad; each packet's CRC is
        checked in RAM, so bad RAM elsewhere shows as "BAD OR MISSING
        PACKET". With no adapter it says "NO ADAPTER ANSWERED". In each case
        it goes back to testing.
    H   send the screen out the HCCA as text (24 lines of 40, CR LF), e.g. to
        a PC on the HCCA cable, or in MAME to a file:
          mame nabupc -hcca null_modem -bitb report.txt
        It reads the text from video RAM, so it needs no main RAM either.

How it works
  It uses no main RAM for itself (that's what is being tested): no stack, no
  variables. Subroutines return through IX / IY, and the few variables (pass
  count, results, first failure) live in video RAM, which is on its own chips.
  The screen is the TMS9918's 40-column text mode with a built-in font, so a
  bad VDP or video RAM will show as a garbled or blank screen, not as RAM
  faults.

Build (GNU z80asm):
  z80asm ramtest.z80 -o ramtest.bin
