<#
  FileWize v2.1 (Find + Duplicates + Cleanup). Trimmed 6 Nov 2026; Cleanup Delete 6 Nov 2026; empty-folder Delete 6 Nov 2026; Delete all copies 6 Nov 2026.
  Finds files by name, by the words inside them and by what they are about; finds exact and near copies;
  lists same filenames in more than one folder, large files, and empty folders.
  From Cleanup you can send a selected file or empty folder to the Recycle Bin after you confirm. From Duplicates you can keep one, keep both, or delete all copies (Recycle Bin, after you confirm). Nothing is moved or renamed unless you confirm it first.
  FileWize does not start with Windows, has no tray icon, and does not file or tidy the Desktop.
  The search engine is a companion program in .\engine (portable Python + a small offline model).
  It listens on 127.0.0.1 only and keeps its index on this computer (%LOCALAPPDATA%\FileWize\index).
  Files: FileWize.ps1 (this, read-only in the Store package). settings.json, activity.json, activity-log.csv, errors.log,
  licence.json and index\ live in %LOCALAPPDATA%\FileWize (Windows removes them when the Store app is uninstalled).
  FileWize is paid: US$24.99 per year through the Microsoft Store, no trial. See the SUBSCRIPTION part.
#>
param(
  [string]$Settings = '',   # other settings file (used for testing in a sandbox)
  [switch]$NoGui,           # load the engine only (for testing)
  [string]$EngineData = '', # other index folder (tests)
  [switch]$Quit             # ask a running FileWize to close
)

