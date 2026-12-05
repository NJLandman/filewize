# Licence notes (FileWize)

## FileWize's own code

No LICENSE file is included on purpose. With no licence, the code can be read but not reused or redistributed. Add a LICENSE file later if that should change.

## Third-party parts

These are downloaded by `engine/build_bundle.sh` at pinned versions and are not stored in this repository.

| Part | Use | Licence recorded in the project |
|---|---|---|
| bge-small-en-v1.5 (Xenova int8 ONNX build) | Meaning search | MIT (per the model card) |
| Python (embeddable build) | Runs the engine | PSF licence |
| onnxruntime, numpy, tokenizers | Embedding model and maths | Each package's own licence |
| pypdfium2 | Reads PDF text | Each package's own licence |
| olefile, striprtf | Reads old Office and RTF files | Each package's own licence |

NICO TO CONFIRM: run a licence check on the package list in `engine/requirements-win.txt` and put the notices in a ThirdPartyNotices file before any distribution. The Store packaging script that generated such a notice file is not part of this repository.

## Things to be aware of before making this public

- The code contains the yearly-subscription check (`ui/parts/2b-licence.ps1`, `ui/parts/3b-subscribe.ps1`). Anyone can read it, and anyone who builds from it can remove it. The author has accepted that and still wants this repository public.
- `NJLandman-seal.png` is the author's maker's mark. It is included so the app displays correctly, and it is not covered by any permission to reuse.
