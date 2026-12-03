#!/bin/sh
# Build the RAM test ROM with GNU z80asm (Debian / Ubuntu package z80asm).
cd "$(dirname "$0")" || exit 1
z80asm ramtest.z80 -o ramtest.bin && ls -l ramtest.bin
