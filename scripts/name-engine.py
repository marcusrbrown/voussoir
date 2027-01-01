#!/usr/bin/env python3
"""Puts Voussoir's name and icon in place of Cra's in a copy of the engine, before it is signed.
Usage: scripts/name-engine.py <Cra Framework.framework> <icon.icns>

Chromium's own pages, such as chrome://extensions, take their texts and pictures from the engine's .pak files. What is compiled
in stays: the names of the framework and its helpers, and the Keychain item. So do the copyright lines, which are Cra's."""
import gzip
import hashlib
import pathlib
import plistlib
import re
import struct
import subprocess
import sys
import tempfile

# Cra's product logo, in the sizes that the engine has (engine/chromium/branding/theme in Cra's repository).
LOGOS = {
    "a3ca933c42c2fa9d613692f62d8fe12e973d9501",
    "397a602adac0798ee18a875b41b26196dfa9a9f4",
    "d44b2f48101a722c117285a80eb7c23d550269be",
    "938e3ce37fe245ba421e9b7e3959fa3909404d07",
    "3d0c6178156fc67433e3527d011d184819706299",
    "c86d9d66cd729f2d98f23202afdb07f23c746728",
}
# How many pictures of it each file has.
COUNTS = {"chrome_100_percent.pak": 2, "chrome_200_percent.pak": 2, "resources.pak": 5}
# Some languages add endings to a name, or write it right after a letter of their own or a placeholder. Not "Crash" or "Crayon".
NAME = re.compile(r"(?<![A-Za-z])Cra(?!sh|yon)")


class Pak:
    """Chromium's data pack, version 5: a header, (id, offset) for each resource and for the end, aliases, and the data."""

    def __init__(self, path: pathlib.Path):
        self.path, data = path, path.read_bytes()
        version, count, aliases = struct.unpack_from("<I4xHH", data)
        if version != 5:
            sys.exit(f"{path.name} is a data pack of version {version}, not 5")
        table = [struct.unpack_from("<HI", data, 12 + 6 * i) for i in range(count + 1)]
        self.header, self.aliases = data[:12], data[12 + 6 * (count + 1) :][: 4 * aliases]
        self.resources = {table[i][0]: data[table[i][1] : table[i + 1][1]] for i in range(count)}

    def write(self) -> None:
        offset, table = 12 + 6 * (len(self.resources) + 1) + len(self.aliases), b""
        for id, data in self.resources.items():
            table += struct.pack("<HI", id, offset)
            offset += len(data)
        self.path.write_bytes(self.header + table + struct.pack("<HI", 0, offset) + self.aliases + b"".join(self.resources.values()))


def unpacked(data: bytes) -> bytes:
    return gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data


def rename(data: bytes) -> bytes:
    old = unpacked(data)
    new = NAME.sub("Voussoir", old.decode()).encode()
    if new == old:
        return data
    return new if old is data else gzip.compress(new, mtime=0)


def main(framework: pathlib.Path, icon: pathlib.Path) -> None:
    resources = framework / "Resources"
    english = Pak(resources / "en.lproj/locale.pak").resources
    credits = {id for id, text in english.items() if b"Cra Authors" in unpacked(text)}
    texts = 0
    for path in sorted(resources.glob("*.lproj/locale.pak")):
        pak = Pak(path)
        new = {id: text if id in credits else rename(text) for id, text in pak.resources.items()}
        texts += sum(new[id] != text for id, text in pak.resources.items())
        pak.resources = new
        pak.write()

    pictures = 0
    with tempfile.TemporaryDirectory() as folder:

        def draw(size: int) -> bytes:
            out = pathlib.Path(folder, f"{size}.png")
            if not out.exists():
                subprocess.run(["sips", "-s", "format", "png", "-z", str(size), str(size), icon, "--out", out], check=True, capture_output=True)
            return out.read_bytes()

        for name, count in COUNTS.items():
            pak = Pak(resources / name)
            logos = [id for id, data in pak.resources.items() if hashlib.sha1(data).hexdigest() in LOGOS]
            if len(logos) != count:
                sys.exit(f"{name} has {len(logos)} pictures of Cra's logo, not {count}. Has it changed? See LOGOS in {__file__}")
            for id in logos:
                pak.resources[id] = draw(struct.unpack_from(">I", pak.resources[id], 16)[0])
            pak.write()
            pictures += count
        (resources / "product_logo_32.png").write_bytes(draw(32))

    # macOS shows these in its settings for notifications.
    for helper in framework.glob("Helpers/*.app"):
        file = helper / "Contents/Info.plist"
        info = plistlib.loads(file.read_bytes())
        for key in ("CFBundleName", "CFBundleDisplayName"):
            info[key] = rename(info[key].encode()).decode()
        file.write_bytes(plistlib.dumps(info))
        if (old := helper / "Contents/Resources/app.icns").exists():
            old.write_bytes(icon.read_bytes())
    print(f"Named the engine: {texts} texts, {pictures} pictures")


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
