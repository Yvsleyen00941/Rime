# Rime

[![Website](https://img.shields.io/badge/Website-yorben.me-08090d?style=flat-square&logo=safari)](https://yorben.me/rime/)
[![Homebrew](https://img.shields.io/badge/Homebrew-cask-FBB040?style=flat-square&logo=homebrew)](https://github.com/Yvsleyen00941/homebrew-tap)
[![Downloads](https://img.shields.io/github/downloads/Yvsleyen00941/Rime/total?style=flat-square&color=28a745&logo=apple)](https://github.com/Yvsleyen00941/Rime/releases)
[![Stars](https://img.shields.io/github/stars/Yvsleyen00941/Rime?style=flat-square&color=yellow)](https://github.com/Yvsleyen00941/Rime/stargazers)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square)](LICENSE)
[![Swift](https://img.shields.io/badge/Swift-5-orange?style=flat-square&logo=swift)](https://swift.org)
[![Platform](https://img.shields.io/badge/Platform-macOS%2027%2B%20%C2%B7%20iPadOS%2026%2B-lightgrey?style=flat-square&logo=apple)](https://yorben.me/rime/)

**Rime is a free, open-source PDF reader for Mac, made for studying.** Only the page is left. Everything around it
freezes over into frosted ice: the desktop and its widgets, the icons, the Dock
and the menu bar. On the Mac and on the iPad.

> [!TIP]
> **Studying for exams?** Pair Rime with [Hup](https://yorben.me/hup/), free for Mac and Windows: open TikTok or Shorts while you should be reading, and a little guy climbs up your browser and smashes the tab shut.

![A page of lecture notes on frosted ice, with Rime's controls below it, made of the same ice](docs/reading.webp)

## What it does

- **Frost from your wallpaper.** The ice is your own desktop picture, blurred,
  brightened and given a fine grain, so it always matches your Mac.
- **It freezes and melts.** Ice grows in from the edges of the screen when you
  open a PDF, and melts away when you switch to another app.
- **Reading like Preview.** It's PDFKit underneath, so pinch, smart zoom,
  scrolling and text selection work exactly as you're used to.
- **Markup other apps understand.** Highlight, underline, notes, rectangles,
  ovals, lines and arrows, in six colours, saved as standard PDF annotations.
  Rime autosaves like Preview, with full undo.
- **Ask about what you read.** Press ⌘K, type a question, and the answer appears
  on the ice beside the lines it came from. See [below](#ask-about-your-pdf).
- **Two PDFs side by side.** Your notes on the left, the exercises on the right,
  each with its own zoom and controls.
- **Controls that step aside.** A slim capsule, cut from the same ice, holds the
  page number, zoom, tools and colours. It fades when the mouse rests and when
  you scroll.
- **Menu bar and Dock:** hidden while you read, or kept visible, in Settings.
  The pages always stay clear of the notch.
- **Export** the PDF with its markup, or the current page as PNG or JPEG.
- Follows **Dark Mode**, and respects **Reduce Motion** and **Reduce
  Transparency**.

| Freezing in | Dark Mode |
|---|---|
| ![Frost growing in from the screen edges over the wallpaper](docs/freezing.webp) | ![Rime in Dark Mode](docs/dark.webp) |

![The control capsule with the shape tools and colours](docs/controls.webp)

## Ask about your PDF

On the Mac and on the iPad, you can ask about what you're reading without leaving
the page.

![An answer on the ice beside the page, with a dotted line to the sentence it came from](docs/ask.webp)

- **In the margin.** Press ⌘K, or click or tap the snowflake, and type a question. The answer
  appears beside the page, with a dotted line to the sentence it came from. If
  that's on another page, one click takes you there.
- **On a few words.** Select some text and choose Explain, Simpler, Example or
  Ask….
- **Keep it or let it go.** Keep an answer as a note in the PDF, ask a follow-up,
  or close it. Closed answers stay as a small snowflake beside the page until you
  close the PDF.
- **No room beside the page?** With two PDFs open, or zoomed in, the ice rises
  over the foot of the page and shows the answer there.

Answers come from Google's Gemini, with your own key. Rime asks for it the first
time; you can make one in [Google AI Studio](https://aistudio.google.com/apikey).
The key stays in the Keychain of the Mac or iPad you type it on, and Rime checks
once with Google that it works. When you ask, your question, the PDF's text and a picture of the page go to
Google; nothing from your PDF is sent before that. Very long PDFs send only the
pages around the one you're on.

Google's [terms](https://ai.google.dev/gemini-api/terms) apply to your key: you
have to be 18 or older, and in the EEA, Switzerland and the UK apps like Rime may
only be used with a key from a project with billing turned on. Gemini can be
wrong, so check the lines it points to. If you never add a key, Rime never goes
online.

Rime asks Google's quickest free model first. If that hasn't started writing after
2.5 seconds, a second model gets the same question, and whichever writes first
gives the answer.

## Two PDFs, side by side

Open two PDFs together, or press ⌥⌘O to open one beside the one you're reading.
The mouse decides which one the shortcuts and tools are for.

![Lecture notes on the left and an exercise sheet on the right, both on the same ice](docs/side-by-side.webp)

## On the iPad

The same idea, made for touch and Apple Pencil. Open a PDF from Files and the
ice grows in over everything; close it and the ice melts back to the edges.

![Marked-up lecture notes on frosted ice on an iPad, with an answer in the margin beside the sentence it came from](docs/ipad-reading.webp)

- **The same ice.** iPadOS keeps the Home Screen wallpaper to itself, so Rime
  freezes one of its own skies (Dawn, Glacier, Dusk or Sage), or any photo you
  pick, such as your own wallpaper. Same recipe as on the Mac: blur,
  saturation, veil and grain.
- **Ask about your PDF.** Tap the snowflake and type a question, or touch and hold
  a word and choose Explain, Simpler, Example or Ask…. The answer appears beside
  the sentence it came from, or on the ice over the foot of the page when the
  iPad is upright. It works with your own Gemini key, [as on the
  Mac](#ask-about-your-pdf).
- **Two PDFs side by side.** The last button in the capsule opens another PDF
  beside the one you're reading, each with its own controls. Write in one while
  you read the other.
- **Write on paper.** New Notes in the file browser makes a notebook of lined
  or plain A4 paper, with the pen out. The pen is PencilKit's, as in Notes:
  pressure, palm rejection and no lag. Write in black, blue, red or green; the
  eraser takes away whole strokes; and whenever you write on the last page, a
  fresh one appears after it. The pen works on any PDF too, and its strokes
  are saved as standard ink annotations, so Preview shows them.
- **Mark up with a finger or Apple Pencil.** With Highlight, Underline, a
  shape or the pen chosen, one finger (or the Pencil) marks the page and two
  fingers scroll. A quick tap with a finger still brings back the controls;
  double-tap on Apple Pencil swaps between the pen and the eraser. Highlights
  snap to whole words as you drag. If **Only Draw with Apple Pencil** is on,
  fingers keep scrolling and only the Pencil marks.
- **The same controls**, plus Close and Undo for touch. Tap the page to bring
  them back; they fade while you read. In a narrow window, colours, shapes and
  tools fold into menus.
- **Touch and hold** any markup (or right-click it) to recolour or delete it, or
  to edit a note.
- **Files and iCloud Drive.** Rime opens PDFs in place and autosaves markup back
  into the file, so a PDF you mark up on the iPad shows the same markup on the
  Mac.
- **Export** shares the PDF with its markup, or the page as PNG or JPEG.
- Turns with the iPad and keeps your place. Status bar and Home indicator:
  hidden while you read, or kept visible, in Settings. Follows Dark Mode,
  Reduce Motion and Reduce Transparency. With a keyboard, the Mac's shortcuts
  work and show up in the menu bar.

![Lecture notes and an exercise sheet side by side on the iPad](docs/ipad-side-by-side.webp)

| Freezing in | Dark Mode |
|---|---|
| ![Frost growing in from the edges over the Files browser](docs/ipad-freezing.webp) | ![Rime on the iPad in Dark Mode](docs/ipad-dark.webp) |

## Keyboard

| Keys | Does |
|---|---|
| ⌘O | Open a PDF |
| ⌥⌘O | Open a PDF beside this one |
| ⌘K | Ask about this PDF |
| ⌘+ ⌘− | Zoom in, zoom out |
| ⌘0 ⌘9 | Actual size, zoom to fit |
| ⌃⌘H ⌃⌘U ⌃⌘N | Highlight, underline, note |
| Esc | Close the question or answer, or back to selecting text |
| ⌥⌘↑ ⌥⌘↓ | Previous page, next page |
| ⇧⌘E | Export |

Right-click any markup to recolour or delete it, or to edit a note. On the iPad
most of these work with a keyboard too (hold ⌘ to see them), plus ⌃⌘P for the pen
and ⌃⌘E for the eraser.

## How it works

- **AppKit and PDFKit**, with `NSDocument` for autosave, Open Recent and undo.
  SwiftUI draws the capsule, the answers, the note editor and Settings.
- **The frost** is rendered with Core Image from the wallpaper, placed the way
  the desktop places it: a Gaussian blur at quarter resolution, a saturation
  lift, a white (or, in Dark Mode, dark) veil and grain. It's cached per
  wallpaper, screen and appearance, so freezing is instant after the first time.
- **The freeze** plays 24 mask frames as a Core Animation keyframe animation.
  Each frame comes from a distance-to-the-edge field roughened with three
  octaves of value noise, with a bright rim along the growing edge.
- **One borderless window** covers the whole screen. While you read, the menu
  bar and Dock hide through the app's presentation options.
- **On the iPad**, UIKit, PDFKit and `UIDocument` do the same jobs, with the
  system's document browser as the library. The pen draws on a PencilKit
  canvas laid over each page; each stroke is saved as an ink annotation that
  also carries the PencilKit stroke, so Rime gets the exact ink back.
  The freeze masks, the markup and the questions are shared with the Mac app; the reader
  sits over the browser, so the frost really does grow in over your files.
- **Questions** go straight from your Mac or iPad to the Gemini API, streamed back as
  they're written. Gemini names the page and quotes the sentence it used; Rime
  looks that sentence up in the PDF to place the answer beside it.
- No dependencies, no tracking, and no network access unless you add a Gemini key.

## Requirements

- Mac: macOS 27 or later. iPad: iPadOS 26 or later.
- Xcode 27 or later to build. The project is generated by
  [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`, and the
  generated project is committed. If you change `project.yml`, run
  `xcodegen generate`.

## Install

**Via Homebrew:**

```sh
brew install --cask Yvsleyen00941/tap/rime
```

**Direct Download:** get `Rime-macOS-v1.1.2.zip` from
[Releases](https://github.com/Yvsleyen00941/Rime/releases), unzip it and move
Rime to Applications. Rime isn't notarized, so the first time macOS won't open
it: go to **System Settings → Privacy & Security** and click **Open Anyway**.

**Build it yourself:**

```sh
xcodebuild -project Rime.xcodeproj -scheme Rime -configuration Release -derivedDataPath build build
ditto build/Build/Products/Release/Rime.app /Applications/Rime.app
```

To open every PDF in Rime, select a PDF in Finder, choose **File → Get Info**,
pick Rime under **Open with** and click **Change All…**.

**On the iPad:** Rime isn't on the App Store. To install it, open
`Rime.xcodeproj` in Xcode, choose the **Rime iPad** scheme and your iPad,
pick your own team under **Signing & Capabilities**, and press Run. A free
Apple account works too, but then the app has to be reinstalled every 7 days.

## Screenshots

Debug builds have a screenshot mode. It captures only Rime's own window, so it
needs no Screen Recording permission, then quits:

```sh
open -a build/Build/Products/Debug/Rime.app notes.pdf --args -RimeShots ~/Desktop/RimeShots
```

The screenshots here show demo lecture notes on the default macOS wallpaper,
and on the iPad, on Rime's Dawn sky. The answer beside the page is a demo answer
too: `-RimeAskCheck <folder>` walks through asking questions with a stand-in for
Gemini, and `-RimeSplitCheck <folder>` through two PDFs side by side. Debug builds
of the iPad app take `-RimeOpen <file name>` to open a PDF from Rime's folder at
launch, `-RimeOpenBeside <file name>` for one beside it, and `-RimeKeepControls YES`
to keep the controls on screen. Add `-RimeFakeGemini YES -RimeAskCheck YES` for the
same walk through asking questions.

## Guides

- [How to read PDFs on a Mac without distractions](https://yorben.me/guides/distraction-free-pdf-reader-mac/)
- [The best free PDF readers for Mac, for studying](https://yorben.me/guides/best-free-pdf-readers-mac/)
- [11 free Mac apps for students](https://yorben.me/guides/free-mac-apps-students/)

## More apps by Yorben

All free, most of them open source.

- **[Frostline](https://github.com/Yvsleyen00941/Frostline)**: Free snow app for Mac and Windows: snow piles up on your windows and a little red plow clears it. [Website](https://yorben.me/frostline/)
- **[Hup](https://github.com/Yvsleyen00941/Hup)**: Study buddy for Mac and Windows: open TikTok or Shorts while you study and a little guy smashes the tab shut. [Website](https://yorben.me/hup/)
- **[Ember](https://github.com/Yvsleyen00941/Ember)**: Shows which app is making your computer hot or filling its memory, with a short glow on that app's own window. For Mac and Windows. [Website](https://yorben.me/ember/)
- **[Selkie](https://github.com/Yvsleyen00941/Selkie)**: Trackpad app for Mac: hold right ⌘ and slide along the edge, and volume rises like a tide, brightness like the sun. [Website](https://yorben.me/selkie/)
- **[Snow for websites](https://github.com/Yvsleyen00941/frostline-snow)**: Frostline's snow on any website, in one line of code. [Website](https://yorben.me/snow/)
- **[Snowfield](https://yorben.me/snowfield/)**: One real map of the world under snow, that everybody draws on together, live. In your browser, free.
- **[Veil](https://github.com/Yvsleyen00941/Veil)**: Focus app for Mac: the whole screen freezes over, except the one or two apps you work in. [Website](https://yorben.me/veil/)
- **[Tape](https://github.com/Yvsleyen00941/Tape)**: Stock ticker in the empty corner beside the Dock. [Website](https://yorben.me/tape/)
- **[Needle](https://github.com/Yvsleyen00941/Needle)**: What’s playing, in the empty corner beside the Dock. [Website](https://yorben.me/needle/)
- **[Cockpit](https://github.com/Yvsleyen00941/Cockpit)**: Your day on one screen, for Mac and iPad. [Website](https://yorben.me/cockpit/)
- **[Waybill](https://github.com/Yvsleyen00941/Waybill)**: A delivery game for iPad, in 3D. [Website](https://yorben.me/waybill/)

## License

MIT. See [LICENSE](LICENSE).
