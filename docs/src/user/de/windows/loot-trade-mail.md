# Beute, Handel und Post

Diese Seite behandelt drei Wege, Gegenstände und Gold zwischen dir und anderen Charakteren zu bewegen: um Gruppenbeute würfeln, mit einem anderen Spieler handeln und den Briefkasten. Sie sagt dir auch, was noch nicht gelesen wird.

## Beute

### Das Beutefenster

WowVision liest das Beutefenster nicht, das die Gegenstände auf einer Leiche oder in einer Truhe auflistet. Dafür gibt es kein Fenster und keine Taste oder kein Menü, das die Beute auflistet. Der einfachste Weg, Beute einzusammeln, ist die Option Automatisch plündern (Auto Loot) des Spiels. Schalte sie in den Spieloptionen ein (siehe [Menüs, Optionen und Dialoge](./system.md#das-optionsfenster-des-spiels)), und alles wird aufgenommen, sobald du plünderst.

Was du aufgenommen hast, wird über die Beutemeldungen angesagt, die das Spiel in deinen Chat schreibt. WowVision spricht sie wie jede andere Chatnachricht, wenn ein Chat-Reiter, der sie zeigt, auf Sprechen gestellt ist. Siehe [Chat](./chat.md).

Dein eigenes Zielmenü enthält die Beuteeinstellungen. Wähle dich selbst als Ziel und drücke Alt+T: Das Menü, das sich öffnet, enthält unter anderem die Einträge des Spiels für Beute und Dungeon-Schwierigkeit, wie ein Rechtsklick auf dein eigenes Porträt. Siehe [Zielerfassung](../world/targeting.md).

### Gruppenbeute würfeln: Bedarf, Gier, Passen

Wenn du in einer Gruppe bist und ein Gegenstand fällt, um den die Gruppe würfelt, öffnet das Spiel für jeden Gegenstand ein Würfelfenster. WowVision gibt dir Tasten, um ohne Maus zu antworten. Sie funktionieren überall im Spiel, und es muss kein Fenster fokussiert sein.

| Taste | Name der Belegung | Was sie tut |
|-------|-------------------|-------------|
| Alt+Strg+Y | Würfel-Tooltip (Roll Tooltip) | Liest den ganzen Tooltip des Gegenstands vor, um den gewürfelt wird: Name, Qualität, Gegenstandsstufe, Werte und Voraussetzungen. |
| Alt+Strg+U | Bedarf würfeln (Roll Need) | Würfelt auf Bedarf. |
| Alt+Strg+I | Gier würfeln (Roll Greed) | Würfelt auf Gier. |
| Alt+Strg+O | Passen (Roll Pass) | Passt. |
| Alt+Strg+P | Bonuswurf (Roll Bonus) | Drückt die Bonuswurf-Schaltfläche, wo das Spiel Bonuswürfe hat. |

All das kannst du im Fenster für die Tastenbelegung ändern. Siehe [Tastenbelegung](../basics/keybindings.md).

Sind mehrere Würfelfenster offen, wirken die Tasten auf das erste sichtbare, immer ein Gegenstand nach dem anderen. Nachdem du es beantwortet hast, geht der nächste Tastendruck an den nächsten Gegenstand. Ist kein Würfelfenster offen, sagt WowVision „Keine Beute.“

WowVision sagt dir Würfe auch von selbst an. Jede der folgenden Ansagen ist eine Einstellung im WowVision-Menü unter Fenster, Beute, und alle drei sind standardmäßig an:

- Würfeln gestartet (Roll Started): Ein Ton erklingt, wenn um einen Gegenstand gewürfelt wird, damit dir ein Wurf mitten im Kampf nicht entgeht. Mit der Einstellung Sound wählst du einen beliebigen WowVision-Ton.
- Gewählten Wurf ansagen (Announce Roll Choice): Die Tasten für Bedarf, Gier und Passen sagen den Wurf, den sie gemacht haben, als ein Wort. Bei einem Gegenstand mit Transmog-Wurf sagt die Gier-Taste Transmog, weil das Spiel diese Schaltfläche an der Stelle von Gier zeigt.
- Gewinner des Wurfs (Roll Winner): Der Gewinner eines Wurfs wird angesagt, zum Beispiel „Anna gewinnt: Schwert“, „Ihr gewinnt“ oder „Alle haben gepasst“. Spricht ein Chat-Tab schon Beutezeilen, sagt es der Chat und diese Ansage bleibt still, damit du es nicht doppelt hörst.

Beispiel: Eine Gruppe würfelt um ein blaues Schwert.

1. Ein Würfelfenster öffnet sich und der Ton Würfeln gestartet erklingt. Drücke Alt+Strg+Y, um den Gegenstand zu hören.
2. Entscheide dich. Drücke Alt+Strg+U für Bedarf, Alt+Strg+I für Gier oder Alt+Strg+O, um zu passen. WowVision sagt den Wurf, den du gemacht hast.
3. Bei manchen Gegenständen bittet dich das Spiel um eine Bestätigung, zum Beispiel „Dieser Gegenstand wird beim Aufheben gebunden“. Das ist ein Popup. Lies es, gehe mit Tab zur Bestätigungsschaltfläche und drücke Eingabe. Siehe [Menüs, Optionen und Dialoge](./system.md#popups-und-bestätigungsdialoge).

Die Taste Bonuswurf gibt es nur in Spielversionen, in denen das Bonuswurf-Fenster existiert, also Retail und WoW: Forever, möglicherweise auch Mists of Pandaria.

Entzauberwürfe werden mit diesen Tasten nicht angeboten.

### Sharpie's Gear Judge beim Würfeln

Ist das Addon Sharpie's Gear Judge installiert (Version 3.2.7 oder neuer; WoW: Forever, Classic Era und The Burning Crusade), sagt Alt+Strg+Y das Urteil von Gear Judge vor dem Tooltip, zum Beispiel „Gear Judge: Aufwertung um 4,2 Prozent, anstelle von Old Ring“, oder dass deine Klasse den Gegenstand nicht benutzen kann. Ohne dieses Addon ändert sich nichts. Das Modul Gear Judge lässt sich im WowVision-Menü abschalten, unter Fenster, Beute.

Zwei weitere Befehle sagen nur das Urteil, mit dem Namen des Gegenstands und ohne den Tooltip. Sie haben keine Taste; im Fenster für die Tastenbelegung kannst du ihnen eine geben.

| Taste | Name der Belegung | Wirkung |
|-----|--------------|--------------|
| Unbelegt | Gear-Judge-Urteil zur Beute (Roll Gear Judge Verdict) | Sagt, was Gear Judge vom Gegenstand hält, um den gewürfelt wird, zum Beispiel „Gold Band, Aufwertung um 4,2 Prozent, anstelle von Old Ring“. |
| Unbelegt | Gear-Judge-Urteile zu allen Beutestücken (All Rolls Gear Judge Verdicts) | Dasselbe für jedes offene Würfelfenster, nummeriert. |

Das Urteil stammt von Gear Judge selbst, für die Spezialisierung, nach der es dich bewertet. Der Prozentwert sagt, um wie viel besser oder schlechter dein ganzer Charakter wird. Bei den beiden Befehlen wird nach einem Gegenstand, den das Spiel noch nicht geladen hat, etwa zwei Sekunden lang erneut gefragt, nach „Der Gegenstand wird geladen.“.

## Handel

Wenn ein anderer Spieler mit dir handelt, öffnet sich das Handelsfenster, und WowVision liest es. Starte einen Handel so, wie es das Spiel tut. Öffne bei anvisiertem Spieler das Zielmenü mit Alt+T, siehe [Zielerfassung](../world/targeting.md), oder benutze die Handelstaste oder den Handelsbefehl des Spiels.

Die Stopps, der Reihe nach:

1. Dein Angebot: dein Name, dann deine sechs Handelsplätze.
2. Geld (Money; deins): das Gold, das du anbietest, oder „Leer“.
3. Das Angebot des anderen Spielers: sein Name, dann seine sechs Plätze.
4. Sein Geld: zum Beispiel „Geld 5 Gold“ oder „Geld Leer“.
5. Die Schaltfläche Handel (Trade).
6. Die Schaltfläche Abbrechen (Cancel).

Jeder Platz liest den Gegenstand, seine Qualitätsfarbe als Wort und die Anzahl, wenn der Stapel größer als eins ist: „Leinenstoff, Weiß x20“ oder „Leer“. Plätze lesen jedes Mal ihren aktuellen Inhalt, wenn du auf sie gehst. Die Plätze des anderen Spielers ändern sich, während er sich entscheidet, gehe also noch einmal auf einen Platz, um zu hören, was jetzt darin liegt.

### Einen Gegenstand in den Handel legen

- Öffne deine Taschen und drücke die Rücktaste auf dem Gegenstand. Bei geöffnetem Handel sagt das Kontextmenü „Zum Handel hinzufügen“, und der Gegenstand wandert in den ersten freien Platz.
- Oder nimm den Gegenstand mit Eingabe oder \\ auf, gehe zu einem deiner Handelsplätze und drücke Eingabe. Siehe [Taschen und Bank](./bags-and-bank.md).
- Um einen Gegenstand wieder herauszunehmen, drücke \\ (Ziehen) auf deinem Handelsplatz und lege ihn dann mit Eingabe auf einem freien Platz in eine Tasche.

(\\ liegt auf deutschen Tastaturen auf Alt Gr+ß; belege die Aktion bei Bedarf um.)

### Gold anbieten

Mit WowVision kannst du dein Gold nicht ins Handelsfenster eintippen. Das Spiel versiegelt das Geldfeld vor Addons, um Spieler vor Betrug zu schützen. Du kannst den Betrag hören, der schon angeboten wird, aber ihn einzugeben ist nur mit der Maus möglich. Wenn du jemandem Gold zahlen musst, schicke es stattdessen per Post (siehe unten).

### Abschließen

Drücke Eingabe auf der Schaltfläche Handel, um zuzustimmen, oder Eingabe auf Abbrechen, um den Handel abzubrechen. Auch Esc bricht ihn ab. Der Handel kommt zustande, wenn beide Seiten zugestimmt haben. WowVision liest die Zustimmungsmarkierung des anderen Spielers nicht, achte also auf die Chatmeldungen des Spiels.

Die Taste Handel annehmen (Accept Trade, Alt+Strg+T) nimmt den offenen Handel von überall an, auch im Kampf, ohne zur Schaltfläche Handel zu gehen: sie klickt die Schaltfläche Handel des Spiels für dich. Nimmt das Spiel deine Zustimmung an, hörst du „Handel angenommen“. Passiert nichts, sagt sie warum: „Kein Handel offen“, „Bereits angenommen, warte auf“ und der Name des anderen Spielers, „Beantworte zuerst das Popup zur Verzauberung“ (eine dir angebotene Verzauberung, die den Gegenstand bindet), oder „Handel kann gerade nicht angenommen werden“.

Ändert der andere Spieler das Angebot, hörst du die Warnung des Spiels, dass er es geändert hat, dieselbe, die Sehende an der Schaltfläche Handel sehen. Ändert er es, nachdem du angenommen hast, verlangt das Spiel eine Sicherheitsabfrage in einem eigenen Fenster, das Addons nicht erreichen und die Tastatur nicht beantworten kann; WowVision sagt „Sicherheitsabfrage, die WowVision nicht erreicht: benutze die Maus, oder brich ab und handle neu“.

## Der Briefkasten

Gehe zu einem Briefkasten und interagiere mit ihm. Das Postfenster öffnet sich, und deine Taschen öffnen sich daneben. (Mit Strg+Tab wechselst du zwischen ihnen.)

Die Stopps, der Reihe nach:

1. Reiter (Tabs): Posteingang (Inbox) und Brief senden (Send Mail). Der, auf dem du bist, sagt „ausgewählt“. Pfeil links und Pfeil rechts wechseln zwischen ihnen, Eingabe schaltet um.
2. Alle öffnen (Open All): eine Schaltfläche, die alles aus deinem Posteingang nimmt, wenn das Spiel sie zeigt.
3. Posteingang: deine Briefe auf dieser Seite.
4. Vorherige Seite und Nächste Seite: nur, wenn es mehr Briefe gibt, als draufpassen.
5. Wenn ein Brief offen ist: der Brief und seine Schaltflächen (siehe unten).
6. Im Reiter Brief senden: das Sendeformular (siehe unten).

### Der Posteingang

Jeder Brief liest, von wem er ist, und den Betreff:

- „Von: Auktionshaus, Betreff: Auktion erfolgreich: Leinenstoff“
- „Von: Thrall, Betreff: Hallo“

Der Posteingang sagt nicht, ob ein Brief Gold oder Gegenstände enthält. Das erfährst du, wenn du ihn öffnest. Ein leerer Posteingang sagt „Leer“.

### Einen Brief lesen und nehmen, was darin ist

Drücke Eingabe auf einem Brief, um ihn zu öffnen. Drücke dann Tab, bis du den geöffneten Brief erreichst (die Seitenschaltflächen, falls vorhanden, kommen zuerst). Sein Stopp liest:

1. Den Absender.
2. Den Betreff.
3. Den Brieftext. Er ist nur da, wenn der Brief Text hat.
4. Bei einem Verkauf oder Kauf im Auktionshaus die Rechnung: den Gegenstand, den Käufer oder Verkäufer, den Verkaufspreis, die Einlage, den Anteil des Auktionshauses und die Summe, die du erhalten hast.
5. Die Anhänge: Brief (Letter) für den Brief selbst, das Gold, wenn er Geld enthält (zum Beispiel „5 Gold 20 Silber“), und jeden Gegenstand mit Name, Farbe und Anzahl: „Leinenstoff, Weiß x 20“. Geld, das schon genommen wurde, liest „Leer“.

Drücke Eingabe auf einem Anhang, um ihn in deine Taschen oder deinen Geldbeutel zu nehmen. Die Anhangsliste schrumpft, während du Dinge nimmst.

Nach dem Brief hat jede der Schaltflächen, die das Spiel zeigt, einen eigenen Stopp: Antworten (Reply), Löschen (Delete), Schließen und Spam melden (Report Spam). Drücke Eingabe, um eine zu benutzen. Löschen entfernt den Brief. Nimm zuerst die Anhänge: Das Spiel fragt eventuell nach, ob du einen Brief wirklich löschen willst, in dem noch etwas liegt.

Ein Nachnahme-Brief (COD) verlangt, dass du bezahlst, wenn du den Gegenstand nimmst. Das Spiel zeigt ein Popup. Siehe [Menüs, Optionen und Dialoge](./system.md#popups-und-bestätigungsdialoge).

Beispiel: einen Auktionsverkauf abholen.

1. Öffne den Briefkasten und drücke Eingabe auf „Von: Auktionshaus, Betreff: Auktion erfolgreich“.
2. Gehe mit Tab zum Brief. Höre dir die Rechnung an.
3. Gehe mit Pfeil runter zum Geldanhang und drücke Eingabe. Das Gold ist in deinem Geldbeutel.
4. Gehe mit Tab zu Löschen (oder Schließen) und drücke Eingabe.

Oder drücke Eingabe auf Alle öffnen, um alles auf einmal zu nehmen.

### Post versenden

(Classic Era, The Burning Crusade und Mists of Pandaria. Der Reiter Brief senden wird in Retail und WoW: Forever noch nicht gelesen.)

Wähle den Reiter Brief senden. Die Stopps sind:

1. Empfänger (Send To): ein Eingabefeld für den Namen des Spielers. Beim Hineingehen mit Tab beginnst du zu tippen.
2. Betreff (Subject): ein Eingabefeld.
3. Nachrichtentext (Body): ein Eingabefeld für den Brieftext.
4. Anhänge (Attachments): die bisher angehängten Gegenstände, gefolgt von Gegenstand hier ablegen (Drop Item), einem leeren Platz, auf dem du einen Gegenstand von deinem Cursor ablegen kannst.
5. Geld senden (Send Money): ein Kontrollkästchen.
6. Nachnahme (COD): ein Kontrollkästchen. Es ist ausgegraut, bis du einen Gegenstand anhängst. Geld senden und Nachnahme sind ein Paar: Schaltest du eins ein, wird das andere ausgeschaltet.
7. Eine Geldgruppe namens Zu sendender Betrag (Amount to Send) oder Nachnahmebetrag (COD Amount), je nach obiger Wahl, mit drei Eingabefeldern: Gold, Silber und Kupfer. Jedes Feld ist ein eigener Stopp, Tab geht also vom einen zum nächsten.
8. Porto (Postage): was das Senden kosten wird.
9. Die Schaltfläche Senden (Send) und die Schaltfläche Abbrechen.

Schickst du Geld oder Gegenstände an einen Spieler, der nicht dein Freund ist, kann das Spiel eine Sicherheitsabfrage in einem Fenster verlangen, das Addons nicht erreichen; Senden scheint dann nichts zu tun, und WowVision sagt „Das Spiel verlangt für diese Post eine Sicherheitsabfrage, die WowVision nicht erreicht“.

Tippen: Gehe mit Tab in ein Eingabefeld und tippe. Tab verlässt das Feld und geht zum nächsten Stopp weiter, Umschalt+Tab geht zurück. Die eigene Tab-Kette des Spiels zwischen den Postfeldern ist abgeschaltet.

Beispiel: 10 Leinenstoff und 5 Silber an einen Freund schicken.

1. Öffne den Reiter Brief senden.
2. Tippe bei Empfänger „Anna“. Drücke Tab.
3. Tippe bei Betreff „Stoff“. Drücke Tab.
4. Tippe bei Nachrichtentext eine Notiz und drücke Tab.
5. Drücke in deinen Taschen die Rücktaste auf dem Leinenstoff (das Kontextmenü sagt „An Post anhängen“). Kehre mit Strg+Tab zurück. Der Stopp Anhänge liest jetzt „Leinenstoff, Weiß x 10“.
6. Gehe mit Tab zu Geld senden; das ist die Voreinstellung des Spiels und sollte ausgewählt sein, du hörst also, dass es angehakt ist. Tippe bei Silber 5.
7. Gehe mit Tab zu Senden und drücke Eingabe.

## Einstellungen und Alarme

Die Würfeltasten kannst du im Fenster für die Tastenbelegung umbelegen. Siehe [Tastenbelegung](../basics/keybindings.md). Im WowVision-Menü hat unter Fenster der Eintrag Beute einen Schalter Aktiviert und die drei oben beschriebenen Würfel-Einstellungen (Würfeln gestartet, Gewählten Wurf ansagen, Gewinner des Wurfs); die Einträge Handel und Post haben jeweils nur einen Schalter Aktiviert. Schaltest du Beute aus, sind die Würfeltasten und die Würfel-Ansagen aus.

Ist das Addon Sku geladen, überlässt WowVision das Handelsfenster und den Briefkasten Sku. Die Würfeltasten bleiben aktiv.

## Fehlerbehebung

- Die Würfeltasten sagen „Keine Beute.“ Es ist kein Würfelfenster offen. Vielleicht ist das Würfeln vorbei, oder das Spiel zeigt es nicht an.
- Ich kann kein Gold in einen Handel eingeben. Das geht mit WowVision nicht. Nutze die Post.
- Der Reiter Brief senden ist leer. In Retail und WoW: Forever wird er noch nicht gelesen.
