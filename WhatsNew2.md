## David's bible App DBA2.v.2.0.9 Android Only (Built in Google Flutter, Not a Ported Web Browser)

### :BuildNo-0057

#### Audio Timer:

- Improved Animation During Countdown.

#### Highlights:

- While Highlighting, Colors stay open.
- Selected verses, now have selectable text, for fine-grain highlighting.
- Long-Press/Click, removes all Highlights from selected verses.
- After Removing Highlights by Long-Press/Click, for a short while, you can Undo it.
- Toggle Word Highlights on/off in settings.
- Toggle Keep Colors Open on/off in settings.
- Setting to choose Word Highlight [Background,Underline,Overline,Underline+Overline].
- Toggle between Unique & Common Verse Highlights, mutually exclusive.
- Ability to Copy your favourite translations Highlights, to the Common Highlights, where applicable.

#### Gallery:

- View All Highlights.
- Choose between: References Only | Include Full Verses | Include Word Highlights
- Search by Book and Chapter,
- Filter by Color Swatch.
- Minor Theme Changes.

### :BuildNo-0056

#### Backup Central:

- Hidden temp/cache files and ota folder from User Backup Selection, as they are Android only and regenerated.

### :BuildNo-0055

#### New: Backup & Restore Centre:

Keep your data safe and move it between Windows and Android.
The Translations, Addons, LLModels, those still have their own backup as well, and will be removed at a later date.

###### Backup
- **Choose what to save:** profile, documents, Bibles, add-ons, audio, AI models, memes, chats and fonts.
- **One zip file:** saved as `DBA2backup_Date_Time.zip`.
- **Windows:** backups go to `Downloads\DBA2backups` by default. The folder is shown on screen and you can change it.
- **Android:** you choose where to save it each time.
- **Clear progress:** has size, current file and time remaining.

###### Restore
- **Content:** Topics, Bookmarks, Notes, Highlights, Documents, Bible Chat, Meme templates and Editor scratchpad can each be skipped, merged or replaced.
- **Daily streak:** Replaced not merged.
- **Histories and settings:** replaced or skipped.
- **Downloads and resources:** Bibles, audio, AI models and fonts start unticked. Open a folder to restore just the files you want, such as one audio Bible or a single model.
- **Review first:** see exactly what will be replaced, merged or left alone before anything changes.
- **Remembered choices:** your options are saved for next time.

###### Safety
- **Undo last restore:** brings back your profile, preferences, documents, memes, chats and settings as they were.
- **Safety copy:** made automatically before each restore. You can delete it when you no longer need it.

###### Good to know
- The app restarts to finish a restore or an undo.
- Large backups take a while and need enough free space.
- Bibles, add-ons, audio, AI models and fonts are not covered by Undo.

#### Documents:
- Info Group split to Fulfilled and Doctrinal, now downloadable, not included.

### :BuildNo-0054

#### App:

- Removed an optomise switch in settings/appearance, Wasn't needed.

#### Search:

- Put a word in double quotes to find that exact word only. `"sea"` finds "sea", but not "disease", "sealed", "search" or "season".
- Quotes also work around a phrase, e.g. `"sea of galilee"` finds those words together, in that order.
- Quoted words are now optional in **Any** mode, just like other words. This is useful when a translation might not use the word you expect.
- New `!` makes a word mandatory, even in **Any** mode. `!sea,` or `!"sea"` or `"!sea"`.
- Mix them freely. `"!sea" !Jesus galilee` requires the exact word "sea" and the word "Jesus", and "galilee" is optional.
- New **Match: Any / All** option. **Any** finds verses with at least one of your words (plus any `!` words). **All** finds only verses that contain every word.
- Words of 1-2 letters can't be searched on their own. They are skipped when optional, but still enforced when quoted alongside a longer word.
- New **?** help icon inside the search box. Tap it (or hover on desktop) for a quick guide to the search syntax and Bible references.
- Changing **Scope** or **Match** re-runs your last search automatically, even when the previous search found nothing.

### :BuildNo-0053

#### Search:

- Put a word in double quotes to find that exact word only. `"sea"` finds "sea" but not "season" or "search".
- Quotes also work around a phrase, e.g. `"sea of galilee"`.
- Mix quoted and unquoted words. `love "neighbour"` finds verses with the exact word "neighbour" and anything containing "love".
- New **Match: Any / All** option. **Any** finds verses with at least one of your words. **All** finds only verses that contain every word. Words in quotes are always required.
- Highlighting is more accurate for quoted searches. `"sea"` no longer highlights the "sea" inside "diseases".
- Search options (Scope, Highlight, Match) now show their labels above the buttons on narrow screens.

### :BuildNo-0052

#### App (For Cheaper Android Models like Samsung FE and A Series):

- Further optomizations to the Sidebar Reveal Widget:
- - A black overlay that fades, instead of using opacity on all content in sidebar.
- - Adding a RepaintBoundary on the sidebars.
- - Changing the sidebar BoxShadow, to a gradient strip.
- - Added an optomise switch in settings/appearance to remove blurRadius from all text in VOTD and buttons.

#### App (Windows Only):

- Some stutter noticed, Temp fix going back to Skia from Impeller Graphical Drivers.

### :BuildNo-0051

#### App:

- Large screens: sidebars open to a max of 500px now.
- Now contains OTA Updater, so after this update, future Android updates will be done within the App itself.
- From API35+ Extra Safe-Padding is needed on certain widgets now, to stop your app from going under the Navigation Bars, on Android. Tested working on API 35 - 37.

### :BuildNo-0050

#### Audio Bible:

- Added: Warszawska Biblia for downloading.

#### Databases:

- Added: Biblia Warszawska Classic 3.1 for downloading.

#### Documents:

- Maps of Times Past added for download.

#### MD Editor:

- Documents, removed updated time on every access, & now show: added, opened, or edited time
- MD Viewer now uses thumbnails and caching for large images.
- Remove unused images menu item now shows [0] how many images are orphaned. Only really needed when pasting and removing lots of images during Markdown file creation.

#### AudioBarPanel:

- Different dropdown.
- Adjusted fore a more symmetrical layout.

### :BuildNo-0049

#### MD Editor:

- Pre-Built Documents are now downloadable, when online.
- Pasting Images from the Clipboard is now possible, for Android use Toolbar Pasteboard icon button.
- Uploading an image is possible via toolbar button.
- Images can be added to tables, tap to zoom and pan.
- images with docs, now export and import to/from zip.

### :BuildNo-0048

#### MD Editor:

- Table Columns now size to max-content, allowing per-column shrinking.
- Tables now scroll horizontally, instead of getting squished on small screens.
- Tables now have Alternating Row-Colors if desired.
- Document Themes now have 5 savable presets plus base color, Light/Dark save independently.
- URL's within tables, are now clickable.

### :BuildNo-0047

#### References:

- Improvement: Now contain Navigation to prev/next Reference Lookups. And click to go back to that reference.

#### History:

- Improvement: Now only specific GoTo verse or direct navigation to a verse, logs to History, Not Paging.

#### Documents Tab:

- Fix: Color bleed over Docs dropdown when selected doc, scrolls under title.

### :BuildNo-0046

#### App:

- Flutter and third-party dependancies updated.

#### Bible-Chat:

- Fixed: llama.cpp engine now included with Windows Store builds, via cmakelist, as download path to Store virtual-path prevented Model Load.

### :BuildNo-0045

#### Documents:

- Create or Edit Markdown Documents, Add New Folder/Group to organise. 
- Export/Import in Settings, Reset Info preset-files to original docs.

#### App:

- Documents in Gallery.
- Chat completly hidden and Settings too, unless on Windows or Android x64, arm64.
- Chat Buttons hidden if Bible Chat turned off in Settings.
- Updated Icons in MenuBtn.

#### Bible Chat:

- Changed Default Promt, to be more explicit.

### :BuildNo-0044

#### App:

- Replaced windows Icon 300x300
- Built MSIX installer and registered for approval and certification on windows store.
- Changed icon.

#### VOTD:

- Fixed: windows stutter with the image animation due to repaint boundry.
- Fixed: Windows maximized screen, zoomed the image looking terrible, 
    Now kept small, replaced repeat image with same color gradient.

### :BuildNo-0043

#### Markdown Editor:

- Removed customize Theme from Options, keep it simple.

### :BuildNo-0042

#### Search:

- Resized min sheet.
- Searchbar Input focus from min, resizes sheet to mid position.
- Pinch to zoom expand on selected verses for Uni-Verse wittnessing tool to open.

#### Markdown Editor:

- Fixed: Light/Dark switch theme customization changes, reverting to default.
- Changed Default Colors to better match theme.

### :BuildNo-0041

#### MemeMaker:

- Text Layer SelectionBox can be hidden in Layers.
- Fill/Outline Text Colors can be swapped.
- Background Layer, now shows Image when image selected, or Color.
- Export Button And Export Option Buttons, Now a Split button.
- Text Layer Fonts now load on first use, instead of interacting with font for it to show.

#### Markdown Editor:

- Paste Options moved from Toolbar to Menu, to not to confuse user operation.
- Paste Options, now allows different verse layouts.
- Added: Paste Options Previewer.

### :BuildNo-0040

#### App:

- SideBar Locking, Now Per-Side-Lock can be chosen. e.g. Editor opens to Topics, but not to Navigation.

#### Help/Docs/Info:

- Ported and now usable, First test in audio Menu as Help.

#### MenuBtn:

- Added: Better Animation than v1.. Changed Timings and Opacity.
- Backdrop now expands automatically according to number of buttons added.

### :BuildNo-0039

#### App:

- Now has MemeMaker with extra-features from v1.

#### MemeMaker:

- Also can hide and lock Text Layers.
- Text Layers can now rotate.
- Background Image, can lock and zoom.

### :BuildNo-0038

#### Search History:

- Now stored in profile.db.

#### Markdown Editor:

- Verses sent to editor: Grouped Verses can be pasted Stacked(line by line) Or Inline, Toolbar setting.
- Verses sent to editor: Verses can Auto-paste at end of doc, Or Paste at Cursor, via BadgeButton, Toolbar setting. 
- Verses sent to editor: Paste at EOF if no cursor position chosen.
- Verses sent to editor: Undo, repopulates verse to paste button.
- All State now goes to profile.db, except undo/redo history, to prevent large unneeded data passing.

### :BuildNo-0037

#### App

- Markdown Editor added.

#### Markdown Editor:

- Selected verses from Search, passed to editor.
- Selected verses from Reader, passed to editor.
- Within Topic/menu "Send to Editor" the complete Topic.
- From Search, choice of inline or verse per-row with consecutive selected verses.
- Independant Light/Dark Mode from App or System, for comfort of reading or writing.
- Full light/Dark theming, within Editor options.
- Quick Export, SaveAs, Open File.
- And Other Features.

#### Reader:

- Bigger Tap Area for FootNotes.

### :BuildNo-0036

#### AI:

- Bible Chat Now integrated with Android, and Desktop versions.
- Copy any chat segment or whole chat.
- Separate Themimg file added.
- Reply quotes and pastes the segment to Ask a Question.
- Android, swipe close, unloads the LLM gguf file from memory.
- - If Audio is playing, it will continue uninterupted, and Model will still unload.
- Windows, On App close or crash, now returns Model Memory, back to system.
- Older Devices, will not be allowed to use AI. 32bit.
- Not enough Memory for GGUF Model, will refuse to load.
- Not enabled by default, toast prompt to enable in settings.
- TopBar Audio replaced by AI button when enabled. To save space, wider devices show both.

### :BuildNo-0035

#### Reader:

- Highlights, now have Box-Highlights and Text-Highlights. See-Settings
- Sidelights added. See-Settings

#### App:

- Updated: AddOns AppFolder changed from databases to addons

### :BuildNo-0034

#### App:

- Added: Daily Streak, Longest Streak, Also now saves to profile so it can be backed up, if you need to reinstall elsewhere.
- Icon Button nudge added to all NavBar btn's, to better center them, L/D have their own nudge.
- IkonBtn nudge added to label in Top appBar, for Daily Streak Numbers, to counteract lineheight. (Vertical centering L/D)
- Fixed a shared Scroll(OT/NT NavBtns) crash, only noticable in debug?

### :BuildNo-0033

#### App:

- Added: Compare verse/verses/browse with multiple translations.
- Added: Compare Gestures, 
    Browse Prev/Next: Swipe left/right, 
    Panel Open/close: Swipe up/down, 
    Compare Close: Swipe multi-finger.
- Left SideBar, now closes on navigation swipe-left, swipe-right/left to change between OT/NT.
- The sideBars now close using [Android Back Button].
- OT/NT Buttons now update when paging chapters in Reader. Could be left stale, otherwise.

#### Audio:

- Adjusted Heights of Add Audio Sheet.
- Auto-Scroll Plus/Minus 5 lines manual scroll adjustment added.
- Fixed: On Android The Reader Page gets scrolled to the top, when DeSync'd audio changes chapter.

#### Search:

- Fixed: Multi-section reference requests, only returning first section, 
- Fixed: Omitting duplicated verses. Now: [bool dedupe = false,]

### :BuildNo-0032


#### Audio:

- DeSync and Auto-Scroll, now use a compact sheet mode.

#### Gallery:

- Swiping right now includes bookmarks -> Notes -> topic-details -> topics-list -> close-SideBar.
- topic-details -> topics-list: Tab like Page transition Animation added.

#### Gestures:

- Two-Finger-Swipe, replaced with, Swipe Left, Swipe Right.

### :BuildNo-0031

#### Audio:

- Fixed: In windows the Reader Page gets scrolled to top, when DeSync'd audio changes chapter.

#### Gallery:

- Pefecting Theme colors in Topics, Notes,Bookmarks.
- Improved Topic Dragging & DragBar-Shape&Style.

#### App:

- Sheets: now have a lot more additions, 
    See top of file, for extensive list: lib\widgets\draggable_snap_sheet.dart

### :BuildNo-0030

#### App:

- Translation Export/Import Now include Strongs and CrossRefs db's
- Replaced Translations, CrossRefs, Strongs, & History, with new snapSheet.
- Fine-tuning sheet-layouts, heights.
- Adusting text & icons & colors, within Sheet Content.

### :BuildNo-0029

#### App:

- History is now ported and integrated.
- Verse Of The Day 24h Changer, now Ported and integrated.
- New: DaggableSnapSheet, installed for Top-Down sheets(beta).
- Optomizations.

#### Gallery:

- Fixed: Topic - Drag down, moving back up one, due to a depreciated call, 
update: onReorder to onReorderItem.
- SearchBox color improvement.

#### VOTD:

- Better movement, and caching.

### :BuildNo-0028

#### App:

- Added: Body Texture can now be turned on/off.
- Added: NavBar Textures can now be turned on/off, per-NavBar.
- Added: Gestures to return the last Cross-Ref Lookup via NavBars.
- Cross-References Now Fully Integrated with ability to Download/Upload Database.
- SnackBars, replaced by toasts.
- Color adjustments when no textures.

### :BuildNo-0027

#### App:

- Strongs Dictionary, Basic port from Tauri2, needs work...
- Strongs Database Fully Integrated with ability to Download/Upload.

#### App:

- Changed icon again...

#### Audio:

- Android Media-Tray, added Double_Clef Note svg.

### :BuildNo-0026
#### App:

- Changed icon.
- Added: Name and Git URL to About.

#### NavBars:

- Added: Textured NavBars for testing.

#### Search:

- Added: Open from Bottom-Nav Menu-Buttons.
- Added: NavBars, Open from Gestures.

### :BuildNo-0025

#### Verse Of The Day VOTD:

- Image Animation, paused while sidebar closed.

#### Audio:

- Timer and Audio, animations stop if not visible to the user, or screen-locked. Battery Optomizations.
- Auto-scroll reader while audio playing, Now turns off, on app change, or screen-lock.

### :BuildNo-0024

#### Search:

- Added Search, as in v1.

### :BuildNo-0023

#### Profile:

- Import profile.db auto refresh, to show Topics, Notes, Bookmarks.

#### Audio:

- AudioController: upgraded depreciated calls. "ConcatenatingAudioSource? _concat;"

#### Gallery:

- Upgraded onIndex to onIndaxItem, depreciated calls in Notes, Topics.
- Bookmarks now use the same Searchbar as Topics & Notes.
- Fixed Topic addTo or Update Dialog, submitting not editing.
- Updated Theme...

#### Uni-Verse:

- Now Fully working and themed.

### :BuildNo-0022

#### Profile:

- Topics, Notes, Bookmarks, Now persisted to database.

#### Settings:

- Can Now Reset All Settings, usefull when importing DBAv1 profiles, as a lot of saved settings are now not needed.
- Added some default Navbar gestures, but can easily be cleared, Any changes you make save to profile instantly.

#### MenuBtn:

- Can now tap the label, not just the button.

### :BuildNo-0021

#### Profile:

- Added: Profile Database Integration
- Highlights Save.
- Theme Saves.
- Sticky chapter Heading Saves.
- Personalization Name Saves.
- Top/Bottom Navbar Gestures Save.

#### Settings:

- Added: Import/Export Profile Database, Import Can Replace or Merge by newest timestame.

### :BuildNo-0020

#### Audio:

- Fixed: Crash, if Loop Mode was Book, and the Android Media controls tried to traverse the book boundry.

#### Reader:

- Added: Note Tap, animated expand/collapse.

#### Notes:

- Fixed: In Notes Tab, in-Note-Edit keyboard comes up, Could close side-bar and keyboard remains.
- Fixed: Can have many note editmodes open together, Now Single edit only.
- Fixed: If Note to Edit, is at the bottom of the screen, the keyboard covers the note, instead of pushing it up into view.

### :BuildNo-0019

#### Right-Sidebar-Content:

- Fits within Android Safe-Area.

#### Gallery:

- Notes, updated to work as in v1.
- Can now swipe between tabs.
- Cannot close tab or open tabs while any dialog is open.
- Android keyboard, is dismissed when changing tab.

#### Reader:

- Added, Note tap in Reader, expands to show Note, DoubleClick or Long-Press to edit.
- DropCap_-_first-Letter, Now becomes Italic as the original, as in Psalms.

### :BuildNo-0018

This Build remains as 0017, nothing new added.

#### Folder Structure:

- Reorganized 75 files.
- Removed all file heading filepath comments

### :BuildNo-0017

#### Right-Sidebar-Content:

- Added Gallery.

#### Gallery:

- Added Bookmarks.
- Added Topics.
- Added Notes.
- Added Uni-Verse Witnessing Tool, for Topical Verse Presentation.

### :BuildNo-0016

#### Right-Sidebar-Content:

- Removed Settings, now only within bottom-sheet.
- Added calls to Settings and AudioPlayer in Bottombar right MenuBtn.

#### Settings:

- Switch Theme Changes.
- Name Personalization.
- About Page & License.

#### Audio:

- New Controller added, replaced two, unmaintained plugins.
- Android Media-tray Controls, Now Navigate Books Not just Chapters, with both Prev/Next.
- New Audio Setting, in settings page, 'On Bible End', restart Book/NT/OT or stop.

#### Theme:

- Updates to settings theme.

### :BuildNo-0015

#### Theme:

- Updates to theme colors.
- Some Reusable Widgets added to global theme space.
- Settings page, re-done in Material3 theme.
- Navbars, buttons Nue look.

### :BuildNo-0014

#### Audio Bibles:

- Improved Save Audio Bible To Local disk Dialog.
- Updated URLs with Fast download links to the Audio-Bibles.

### :BuildNo-0013

#### Icons:

- Different icons, colors, sizes, positions.

#### Audio Bibles:

- Ability to download Audio-Bibles from online, and backup locally for offline restore.

### :BuildNo-0012

#### Translations:

- Deleting a translation gives option to save it locally.
- Export Button, exports the Bibles folder in appData to a zip file.
- Import allows importing from, .db, .dba, and multiple translations in .zip files.

#### Reader:

- Can Now Split-view Two Bible-translations.

### :BuildNo-0011

#### Translations:

- Ships without the eng_kjv.db, 40MB smaller
- First run prompts to download, or upload a bible translation.
- 

### :BuildNo-(0001-0010)

#### Reader:

- Fast opening Sidebars, no stutter.
- Light/Dark Theme.

#### Highlights:

- Integrated as in v.1 (Not yet Persistent, No Profile DB yet)

#### Settings:

- Light/Dark/System
- Swipe/DoubleClick/Etc. Top/Bottom Gestures for opening, running widgets.
- Chapter Sticky Header

#### Audio:

- Fully Working Audio, with Reader Sync/Desync, as in v.1...
- Smooth AutoScroll.
- SeekBar Brings Reader-Text with it.
- Slight UI changes.
- Improved UI for Audio Bible Import.