# EasyAnonymizer

SwiftPM macOS app (Apple Silicon, macOS 15+) on EasyKit 1.0. Removes everything identifying from any file, on the Mac only.
Finder menu or drop window → list with switches → checked copy next to the original.

- `Sources/AnonymizerCore`: no UI. `Engine/Job.swift` is the way in (read → find → save); a `Job` is a tree of `OpenFile`s.
  - `Formats/`: one `OpenFile` per format gives `units` (texts), `objects` (faces, plates), `metadata`, `children` (files
    inside) and writes a copy from `Edits`. `Opener` picks the reader by content, then by name.
  - `Detect/`: `Patterns` (numbers with checksums), `Names`, `Words`, `FieldNames` (what a column title says), `Detector` (runs all,
    then `link()`: what was found once is found everywhere), `StandIns` (same person → same replacement), `Doubts` (every find
    passes it: words of programs, packages, licences and public services that only look private).
  - `Vision/`: text, faces, plates. Two small networks (`Resources/PlateDetector.mlmodelc`, `FaceDetector.mlmodelc`, made by
    `scripts/convert-*-model.py`) look at the whole picture and at parts of 640 pixels; photos also in all four directions, because they
    take the mouth for the eyes when a face is upside down. Films twice a second; a track then keeps its `turn`, and if that is unclear the whole face counts as the eyes.
    `MediaFile.way` first finds out whether the whole film is the wrong way round: then everything is looked for in the upright picture. Apple's face detection alone misses small, turned and dark faces. `PageLayout`
    puts read lines in order and says which label or column a value belongs to; turned pages are read a second time upright.
  - `AI/`: Apple's on-device model, macOS 26+. `Plan` reads wishes by rule first.
- `Sources/EasyAnonymizer`: the app. `Session` = one window. `Sources/FinderExtension` + `FinderRequest`: the menu leaves
  a note in the app group folder `requests/` and opens `easyanonymizer://request/<uuid>`.
- `Sources/anonymize`: command line tool, for tests. `--list --where` shows for each find the place, the rule's rank and the words around it.

## Rules
- **Nothing leaves the Mac.** The app is sandboxed without a network entitlement; only `SystemLanguageModel`, never
  Private Cloud Compute. `PromiseTests` checks both.
- **Text formats are changed in place** (`SplicedFile`): only the found characters, so formatting and structure survive.
- **Covers are solid.** No blur, no pixels: both can be undone. PDF pages with a cover become pictures plus an invisible text
  layer; a box over a PDF would leave the text underneath.
- **The original is never changed**, and a copy appears next to it only after `check` has read it again. What `check` finds
  is repaired (`repair`) and written again, up to three rounds. What is still left is shown to the user.
- **Unpacked files and previews go only into a `WorkFolder`**: gone with the job, and cleared when the app starts and quits.
- **Files attached inside old Office files**: a .docx, .xlsx or .pptx is anonymized itself and filled up to its old length as an archive comment (`ZipArchive.filled`; Excel opens
  nothing if there is no real document there, or anything behind its end). Texts and pictures in `Ole10Native` are opened too and filled up with spaces (`SplicedFile.maxBytes`: if the copy gets too long, no replacement is longer than what it
  replaces). Everything else (PDF, programs) can't be changed in place: listed as "Attached file" and zeroed.
- **Picture data is not text** (`BinaryFile.clean`): letters in it look like names, and changing them breaks the picture. Office for Mac keeps drawings a second time as a PDF: taken out.
  Old Excel cuts pictures into records of 8 kB; never write over the marks between them (`BinaryFile.findPictures`).
- **Every Mac finds the same.** Whether a word is an everyday word is asked from the app's own list (`Words`, `Resources/Words.txt`, made by
  `scripts/make-words.sh`), never from `NLEmbedding`, lemmas or the spell checker: macOS loads those dictionaries on demand, and on a Mac without the German one
  rare names stayed without a word. `Names.tagged` (Apple's name recognition) differs between Macs, too: it may only add finds, no rule may need it.
- **A made-up value must not be in the original.** A day moved by 40 is another day of the list, "250 €" became "100 €" next to a real one: nobody can tell them apart, and `check` said something
  was left. `StandIns` avoids what is in the file; what still meets is recognised by `Job.madeUp`. Different values stay different, or the copy is useless for analysis.
- **Say what wasn't checked** (`coverage`, `notes`). Never claim more.
- Search patterns must survive any text: `Detector.inPieces` cuts endless runs. `SpeedTests` holds the bad cases.
- Finder extension: never register a volume root (see EasyNewFile's CLAUDE.md, WatchList).

## Build and test
- `swift test`: units. `FoundBeforeTests` holds everything that slipped through once: add to it with every fix. `Tests/Leak/run.sh [--no-model]`: one made-up person hidden in ~50 formats, read back by independent
  Python libraries; run it in both modes after every change to detection or formats.
- `Tests/Everyday/compare.py <old anonymize> <new anonymize> [folder]` shows what a change finds more or less: first on the made-up documents
  there, then on a folder of real ones. A word added to `FieldNames` needs this most ("parent" once renamed `kind: Deployment`).
- `Tests/Everyday/everything_on.py <anonymize> <folder>`: dates and amounts are off by default, so no other run sees them. Turns every switch on and says what is left and which
  formulas changed. Without it `$CN$53` was taken for 53 dollars and broke 1,452 formulas of a real table.
- After a change to detection also run a copy of a real code project (the copy of a Swift package must still build) and compare the
  finds in many real documents with the run before: a rule for one kind of file easily loses names in another.
- `Tests/Film/run.sh <photo> […]`: makes films with a moving camera out of photos with faces or plates and looks at every frame of the copies.
  Known on 1 Jan 2027: 12 of 1,782 views of a face or plate uncovered, all a strip at the very edge while it comes in or leaves.
- **Films made from photos don't show what real ones do**: there nearly everything was found while real street films had most plates and faces open. After a change to
  `Vision/` or `MediaFormat` also run real films and `Tests/Film/check_faces.py` / `check_plates.py`. Free ones on Wikimedia Commons: "Vespero en Hong Kong Island (2014) 02",
  "Marsz 4 czerwca 2023", "Calle Preciados Madrid" (faces), "Dashcam Recording (urban)" (plates). Known on 1 Jan 2027, views not covered: 1 of 214, 26 of 1,484, 0 of 123
  faces; 10 of 344 plates, of which most are no plates. Never publish pictures of the people in them.
  `Tests/Film/turned.sh` does the same with the films upside down and sideways; before `way` two thirds of the faces stayed open there.
- `./build.sh [--install]`: `build/EasyAnonymizer.app`. Ask the owner before `--install` or relaunching Finder.
- Look at the screens without a window: `SCREENS_TO=<folder> .build/debug/EasyAnonymizer <absolute file paths>` writes PNGs
  (debug builds only; glass buttons look plain there; German only from a bundle with `de.lproj`, started with `-AppleLanguages "(de)"`).
- Prove the network block: `PROBE_PORT=<port>` in a debug build inside the bundle.
- **GitHub builds with an older Xcode than this Mac**, and the unit tests only see the debug build. `scripts/start-check.sh <app>` starts the finished app and runs the release build over example files; CI and the release
  do it before anything is published. Before tagging, also start what GitHub built here: `gh run download <ci run> -n EasyAnonymizer-test`. 0.1.0 passed every test and a local rehearsal and quit at every start
  (a function as a `@TaskLocal` value, see `Recognition.Fault`).
- Version: `VERSION`; CFBundleVersion is the commit count. Releases: tag `v<VERSION>`; only the owner pushes tags.
  The update key's public half is `sparkle_public_key`; the private half is in the owner's login keychain (account `de.sakros.EasyAnonymizer`).
