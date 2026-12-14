# FileWize

FileWize is a small Windows desktop app that finds files on a busy computer. You type what you remember, and it looks at the file name, the words inside the document, and what the document is about. A search for "vehicle allowance policy" can find a PDF that only says "car allowance".

Everything stays on the computer. The search index is built locally and nothing is uploaded.

## What it does

- **Find**: by name, by the words inside, and by meaning. It reads PDF, Word (`.docx` and `.doc`), Excel, PowerPoint, OpenDocument files, text and Outlook email (`.msg`, `.eml`). Each result shows a short piece of the matching text. Scanned PDFs are not read, because there is no OCR.
- **Duplicates**: exact copies, and near copies with different names. You can keep one, keep both, or send extra copies to the Recycle Bin. Plain text notes can be merged after a preview.
- **Cleanup**: lists large files, same-named files in several folders, and empty folders.
- It does not move or rename your files. Deleting always asks first and goes to the Recycle Bin.

## How it was built

Nico Landman built FileWize with Grok Bot. A dedicated FileWize bot wrote the code and the tests from his specification, and he decided each change and approved each install on his own laptop.

- The window is Windows PowerShell 5.1 with WinForms, with sharp text on every monitor and framed buttons.
- The reading and search engine is a small Python program (`engine/fwengine`) that listens only on `127.0.0.1`, with a token on every call. It uses SQLite with full-text search plus a small local embedding model (bge-small-en-v1.5, int8, ONNX).
- `engine/build_bundle.sh` builds the portable Windows engine folder from pinned, hash-checked downloads.

## Status

- Version 2.x (the Find, Duplicates and Cleanup version) runs on the author's laptop.
- It is a one-off US$9.99 purchase on the Microsoft Store, with no trial and no subscription. The Store packaging is prepared and is not part of this repository. The licence check in this snapshot dates from an earlier yearly-subscription plan and stays visible in the code. The author has accepted that anyone who reads this repository can see it.
- Tests in `tests/` ran against sample files in a temporary folder. The Python tests (`test_engine.py` and the others) need the Windows engine bundle or a matching Python environment.

## What is in this repository

- `FileWize.ps1`: the built window script.
- `ui/parts/`: the source parts of the window, and `ui/build.py`. The build script also needs the older v1.2 window script and a Store helper script, neither of which is included, so the script cannot be rebuilt from this repository alone.
- `engine/`: the search engine and the bundle builder.
- `tests/`: engine and window tests with generated sample files.
- `assets/` and `NJLandman-seal.png`: the app icon and the maker's mark.

Not included: user data, indexes, settings, installers, Store packaging, the Store listing and any signing material.

## Licence

No licence is granted yet. The code is visible here, and all rights are reserved by the author. See `LICENSE-NOTES.md`. The maker's mark and the FileWize name and icon are not licensed for reuse.
