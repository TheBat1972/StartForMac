# Presentation

A Mac app for creating and editing PowerPoint presentations (.pptx). Russian and English, light and dark themes.

## Build

```
./build.sh dev      # fast, only what changed
./build.sh          # regular build (arm64 + Intel)
```

Intermediate files are kept in `build/`. Signing settings come from `.sign.local`, or from `../../.sign.local` if there is none.

## Compatibility rule

File parts that an edit did not touch are written back byte for byte. Whatever the app cannot change (SmartArt, macros, charts) stays in the file. The result is read back and checked before writing, and a copy of the file is put into `~/Library/Application Support/Presentation/Backups` before it is first overwritten.

## Not there yet

- in animations: colour changes, sounds and click-on-object triggers (they are kept in the file);
- editing charts, SmartArt and merged cells;
- password-protected files;
- in old .ppt files: animations, transitions, notes, video and freeform curves. Slides open with text, pictures, simple shapes and backgrounds and are saved as .pptx (the .ppt itself is not changed);
- moving slides between presentations;
- editing the slide master.
