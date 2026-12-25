# Document

A Mac word processor for Word files (.docx). Russian and English, light and dark themes.

```
./build.sh dev      # fast, only what changed
./build.sh          # regular build (arm64 + Intel)
```

Paragraphs you did not touch go back to the file exactly as they were; so do all parts the app does not know. The result is read back and checked before writing, and a copy of the file is put into `~/Library/Application Support/Document/Backups` before it is first overwritten.
