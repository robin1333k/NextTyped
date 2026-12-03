# NextTyped

[English](README.md)

![NextTyped Einstellungen, Bereich Über](docs/images/settings-about-light.png)

NextTyped ist eine Menüleisten-App für den Mac. Während du tippst, zeigt sie am Cursor grauen Text, der die nächsten Wörter vorhersagt. Sie funktioniert in jeder App, die ihren Text über die Bedienungshilfen-Schnittstelle von macOS teilt.

- `Tab` übernimmt ein Wort.
- `⌥Tab` übernimmt den ganzen Vorschlag.
- `Esc` blendet ihn aus.

Ein Sprachmodell läuft über Apple MLX auf dem Mac. Nichts, was du tippst, verlässt den Rechner, und die App sendet keine Telemetrie. Eingefügt wird erst, wenn du `Tab` oder `⌥Tab` drückst.

## Installation

Du brauchst einen Mac mit Apple-Chip, macOS 14 oder neuer und etwa 4 GB freien Speicher für das Modell.

Die App ist nicht notarisiert. Dafür braucht es ein kostenpflichtiges Apple-Entwicklerkonto, das dieses Projekt nicht hat. macOS blockiert deshalb den ersten Start mit dem Hinweis, Apple könne die App nicht überprüfen. Du erlaubst sie einmal:

1. Lade `NextTyped-<version>.dmg` von der Seite [Releases](https://github.com/robin1333k/NextTyped/releases).
2. Öffne das DMG und zieh `NextTyped.app` in `Programme`. Starte sie von dort, nicht aus dem DMG oder aus `Downloads`. Startest du sie woanders, bietet die App an, sich selbst nach `Programme` zu verschieben.
3. Starte NextTyped. macOS verweigert das Öffnen.
4. Öffne Systemeinstellungen, Datenschutz & Sicherheit. Weiter unten steht NextTyped. Klick auf **Dennoch öffnen**, starte die App erneut und bestätige. Das ist einmalig, nicht bei jedem Start.
5. Erlaube **Bedienungshilfen**, wenn die App fragt. Das ist die einzige Berechtigung, die sie braucht: Sie liest das Textfeld, in dem du tippst, und fügt das Wort ein, das du übernimmst.
6. Beim ersten Start lädt die App das Modell [Qwen3.5-4B-Base](https://huggingface.co/Robin1333k/Qwen3.5-4B-Base-MLX-6bit) von Hugging Face, 3,2 GB. Die Menüleiste zeigt den Fortschritt. Danach arbeitet die App offline.

Die App sucht außerdem einmal am Tag nach Updates. Der Update-Feed ist noch nicht veröffentlicht, die Suche findet also nichts. Du kannst sie unter Einstellungen, Über abschalten.

Wie du die App und alles, was sie anlegt, wieder entfernst, steht in [docs/uninstall.md](docs/uninstall.md) (Englisch).

## Wo sie funktioniert

| App | Stand |
| --- | --- |
| TextEdit, mehrzeilige Formularfelder in Safari | funktioniert, grauer Text am Cursor |
| Apple Notizen, claude.ai in Safari, Claude Desktop | funktioniert, Größe aus der Zeilenhöhe, eine Blase unter der Zeile, wenn der Text umbricht |
| Terminals | standardmäßig aus, weil die Shell `Tab` braucht. Pro App einschaltbar |
| Mail, Nachrichtentext | funktioniert nicht, Mail teilt keinen Text |
| Chrome, Word und alle anderen Apps | nicht getestet |

Belege und Datum für jede Zeile stehen in [docs/compatibility.md](docs/compatibility.md) (Englisch).

![NextTyped Einstellungen, Bereich Datenschutz](docs/images/settings-privacy-dark.png)

## Grenzen

- Deutsche Vorschläge sind öfter falsch als englische oder klingen wie wörtlich übersetzt. Das Modell hat einige Milliarden Parameter. Deutsche Vorschläge lassen sich in den Einstellungen abschalten.
- Absätze mit Hebräisch, Arabisch oder anderem Text von rechts nach links bekommen keinen Vorschlag.
- Die App ist nicht notarisiert, siehe Installation.

## Aus dem Quellcode bauen

Du brauchst einen Mac mit Apple-Chip, macOS 14 oder neuer, das volle Xcode und XcodeGen (`brew install xcodegen`).

```bash
cd NextTypedCore && swift test
```

```bash
xcodegen generate && open NextTyped.xcodeproj
```

Das selbst signierte Zertifikat `NextTyped Dev`, mit dem `scripts/build-app.sh` signiert, legst du an wie im englischen [README](README.md#local-signing) beschrieben.

## Credits

Robin Klotz hat NextTyped entworfen und mit Claude Code als Programmierwerkzeug gebaut. Lizenz: [MIT](LICENSE).
