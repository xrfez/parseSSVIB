# `.vib` signature file byte layout

A signature file has a 47-byte header followed by 26-byte frames to the end of the file.
All multibyte numbers are little-endian. `float32` is IEEE 754 binary32, and `int16` is
signed two's complement.

Read the first four bytes to identify the kind. The first three must be ASCII `VIB`
(`56 49 42` in hex). A fourth byte of 11 (`0B` in hex) identifies a signature file.
A value of 6 identifies a different kind of `.vib` file, with 36-byte records. Other
values after `VIB` indicate an unknown kind.

## Header

Offsets start at byte 0 of the file.

| Offset | Bytes | Type | Field | Meaning | Unit |
|---:|---:|---|---|---|---|
| 0 | 3 | `ascii` | `magic` | The literal `VIB` | — |
| 3 | 1 | `uint8` | `channelsPerFrame` | Values per frame, 11 for this kind | values |
| 4 | 4 | `float32` | `valveCal` | Valve displacement (LVDT) calibration | unknown |
| 8 | 4 | `float32` | `massCal` | Mass displacement (LVDT) calibration | unknown |
| 12 | 4 | `float32` | `unknown12` | Unknown | unknown |
| 16 | 4 | `float32` | `unknown16` | Unknown | unknown |
| 20 | 4 | `float32` | `holdDownLb` | Hold-down weight | lb |
| 24 | 4 | `float32` | `sensitivity1` | First accelerometer sensitivity | mV/g |
| 28 | 4 | `float32` | `sensitivity2` | Second accelerometer sensitivity | mV/g |
| 32 | 4 | `float32` | `baseplateLb` | Baseplate weight | lb |
| 36 | 4 | `float32` | `massLb` | Reaction-mass weight | lb |
| 40 | 1 | `uint8` | `second` | UTC second, 0–60 | second |
| 41 | 1 | `uint8` | `minute` | UTC minute, 0–59 | minute |
| 42 | 1 | `uint8` | `hour` | UTC hour, 0–23 | hour |
| 43 | 1 | `uint8` | `day` | UTC day of the month, starting at 1 | day |
| 44 | 1 | `uint8` | `month` | UTC month, 1–12 | month |
| 45 | 2 | `uint16` | `year` | UTC calendar year, 1970–9999 | year |

The last six fields give the UTC recording start to whole-second precision. Read each
as a binary integer. The two sensitivities were equal in every file seen, and their
sensor assignments are unknown.

## Frame

Offsets start at byte 0 of each frame. Frame `k`, counting from zero, starts at file
offset `47 + 26 * k`.

| Offset | Bytes | Type | Channel | Meaning | Unit |
|---:|---:|---|---|---|---|
| 0 | 2 | `int16` | `vcReference` | Reference (pilot) | counts |
| 2 | 2 | `int16` | `vcBaseplateA` | Baseplate acceleration, set A | counts |
| 4 | 2 | `int16` | `vcMassA` | Reaction-mass acceleration, set A | counts |
| 6 | 2 | `int16` | `vcBaseplateB` | Baseplate acceleration, set B | counts |
| 8 | 2 | `int16` | `vcMassB` | Reaction-mass acceleration, set B | counts |
| 10 | 2 | `int16` | `vcTorqueMotor` | Torque-motor current | counts |
| 12 | 2 | `int16` | `vcValve` | Valve displacement | counts |
| 14 | 2 | `int16` | `vcMassStroke` | Mass displacement | counts |
| 16 | 2 | `int16` | `vcDrive` | Probable drive output | counts |
| 18 | 4 | `float32` | `vvDriveRatio` | Per-cycle value that tracks drive divided by ground force | unknown |
| 22 | 4 | `float32` | `vvCycle2` | Unknown per-cycle value | unknown |

The two float values update once per sweep cycle. Keep every sign as recorded. Neither
the file nor this page defines what a positive value means.

After checking that the header is present, subtract 47 from the file size and divide
by 26. The integer quotient is the number of whole frames. A nonzero remainder gives
the number of bytes in a partial final frame, a sign the copy was cut short. A cut
exactly at a frame boundary leaves no remainder. The library requires at least one
whole frame and by default refuses a partial final frame.

The file omits the sample interval. The library defaults to 500 µs (0.5 ms), the
interval of every file seen.

## What the file does not say

- No checksum.
- No sample count. Count frames from the file size.
- No controller serial number.
- No trigger time or trigger frame. The header gives the recording start.

See [limits and errors](limits.md) for the library's defaults and how it reports
incomplete files.

## Read a file in Python

Save the example as `read_vib.py` and run `python3 read_vib.py 0001.VIB`. It prints
the same three lines as the [Nim example](guide/read-a-file.md) for the same synthetic file.
It reads complete files only: one without a frame, or cut short, ends it with Python's own error.

```python
import struct
import sys
from pathlib import Path

path = Path(sys.argv[1])
with path.open("rb") as source:
    header = source.read(47)
    if header[:4] != b"VIB\x0b":
        raise SystemExit("expected a .vib signature file")
    second, minute, hour, day, month, year = struct.unpack_from("<5BH", header, 40)
    body = source.read()

frame = struct.Struct("<9h2f")
largest = max(values[0] for values in frame.iter_unpack(body))
start = f"{year:04d}-{month:02d}-{day:02d}T{hour:02d}:{minute:02d}:{second:02d}.000000Z"
print(f"{path.name}: recording began {start}")
print(f"{len(body) // frame.size} frames, one every 500.0 us")
print(f"largest reference value: {largest:.1f} counts")
```

```text
0001.VIB: recording began 2001-02-03T04:05:06.000000Z
6601 frames, one every 500.0 us
largest reference value: 15000.0 counts
```
