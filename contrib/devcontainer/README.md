# A minimal container for building and testing parseSSVIB

This folder holds a small, self-contained build environment: what the project's CI uses, and
clang for the libFuzzer target. CI builds it and runs the tests in it; to work in it yourself, put it where you need it.

- `Dockerfile`: Ubuntu 24.04, gcc and clang, git, and Nim 2.4.4 (the version CI uses) with atlas, nimble
  and nph, the formatter (on x86-64; nph has no program for arm64, such as Apple's processors).
- `devcontainer.json`: opens the repository in that container (VS Code, Cursor, or any editor
  that reads devcontainer files) and fetches the dependencies (`atlas rep atlas.lock`).

## With an editor that supports dev containers

1. Copy this folder to `.devcontainer/` at the repository's root:
   `cp -r contrib/devcontainer .devcontainer`

   The copy is yours: Git shows it as untracked, so leave it out of your commits.

2. Open the repository and choose "Reopen in Container".

## With Docker alone

The same on Linux, macOS (Intel and Apple) and Windows (PowerShell):

    docker build -t parsessvib-dev contrib/devcontainer
    docker run --rm -it -v "${PWD}:/src" -w /src parsessvib-dev bash
    atlas rep atlas.lock        # the dependencies, at the commits atlas.lock names

`atlas rep` also puts back the lock's copies of `nim.cfg` and the nimble file: commit your own changes
to them first. An editor that opens the container runs it once, when it makes the container.

On Linux, when `id -u` does not say 1000, build it with your own numbers, or the container cannot write
into the folder: `docker build --build-arg USER_UID=$(id -u) --build-arg USER_GID=$(id -g) ...`

On Windows the build is quicker with the repository inside WSL than on a Windows drive. The container is Linux on
every system: what runs only on Windows is tested by CI.

## Inside the container

    nim test                    # the test suite, several files at a time
    nim test tdecode            # one test file, or several names
    nim testRelease             # the same in -d:release and -d:danger; takes names too
    nim asan                    # the same under AddressSanitizer (clang); takes names too
    nim bench                   # decoder speed on synthetic files
    nim fmt                     # format every file (x86-64 only)
    nim docs                    # the HTML documentation

Options come only after a name (`nim test tdecode --once`); the header of `tests/tester.nim` lists them.

The header of `tests/fuzz/fuzzparse.nim` says how to build the libFuzzer target with clang.
