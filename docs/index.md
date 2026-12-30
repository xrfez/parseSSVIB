# parseSSVIB: where to read what

For people and for coding agents. Start here, and read the one page your task needs.

| You want to | Read |
|---|---|
| read a `.vib` file, and know what each channel is | [guide/read-a-file.md](guide/read-a-file.md) |
| read the file in another language, or know the byte layout | [`.vib` byte layout](format.md) |
| know where the trigger is, and how sure that is | [guide/read-a-file.md](guide/read-a-file.md#the-trigger) |
| turn counts into pounds-force, g or percent, or compute the ground force | [guide/read-a-file.md](guide/read-a-file.md#units) |
| write a file as SEG-Y or SEG-D | [guide/write-segy-segd.md](guide/write-segy-segd.md) |
| convert a whole folder to SEG-Y, keeping the source paths | [A whole day's folder](guide/many-files.md#a-whole-days-folder) |
| find out why my program does not open the SEG-Y file | [Which file for which reader](guide/write-segy-segd.md#which-file-for-which-reader) |
| know the trace codes, the trace order and the time axis of a written file | [guide/write-segy-segd.md](guide/write-segy-segd.md#traces-codes-and-types) |
| get the header, the trigger and the weights back out of a written file | [guide/write-segy-segd.md](guide/write-segy-segd.md#the-shot-block) |
| list or decode many files, use threads, put many shots in one file | [guide/many-files.md](guide/many-files.md) |
| know what the file does not say, what an error means, or the common mistakes | [limits.md](limits.md) |
| look up a function, a type or what it raises | [api.md](api.md) |
| build, test or change the library's code | [architecture.md](architecture.md) |

Each code block marked `nim` is a whole program. Those that read `.vib` files take the paths
from the command line.
