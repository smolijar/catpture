"""Embed the existing PNG in wxWidgets and in the Windows icon container."""
from pathlib import Path
import re
import struct
import sys

out = Path(sys.argv[1])
version = sys.argv[2]
assert re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
logo = Path("Docs/icon.png").read_bytes()
width, height = struct.unpack(">II", logo[16:24])
assert width == height == 128
entry = struct.pack("<HHHBBBBHHII", 0, 1, 1, width, height, 0, 0, 1, 32, len(logo), 22)
(out / "catpture.ico").write_bytes(entry + logo)
(out / "resources.h").write_text(
    f'#define CATPTURE_VERSION "{version}"\n'
    'constexpr unsigned char iconPNG[] = {\n' +
    '\n'.join(','.join(map(str, logo[i:i+32])) + ',' for i in range(0,len(logo),32)) +
    '\n};\n')
(out / "version.rc").write_text(f"""
#include <windows.h>
aaa_catpture ICON "catpture.ico"
1 VERSIONINFO
FILEVERSION {version.replace('.',',')},0
PRODUCTVERSION {version.replace('.',',')},0
FILETYPE VFT_APP
BEGIN
 BLOCK "StringFileInfo"
 BEGIN
  BLOCK "040904b0"
  BEGIN
   VALUE "FileDescription", "Catpture"
   VALUE "ProductName", "Catpture"
   VALUE "ProductVersion", "{version}"
   VALUE "FileVersion", "{version}"
  END
 END
 BLOCK "VarFileInfo"
 BEGIN
  VALUE "Translation", 0x409, 1200
 END
END
#define wxUSE_RC_MANIFEST 1
#define wxUSE_DPI_AWARE_MANIFEST 2
#include "wx/msw/wx.rc"
""")
