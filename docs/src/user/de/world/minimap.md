# Minimap

Ein sehender Spieler sieht Questgeber, Händler, Kräuter und Erz als Punkte auf der Minikarte und kann mit der Maus über einen Punkt fahren, um seinen Namen zu lesen. WowVision kann das Bild der Minikarte nicht ansehen. Der Minikarten-Scanner (Minimap Scanner) fragt das Spiel Punkt für Punkt, ob die Minikarte dort etwas zeigt, und schaltet deine Aufspür-Arten gruppenweise ein, um zu erfahren, welcher Art jeder Punkt ist. Die gefundenen Punkte führt er im [Scanner](scanner.md) auf, damit du zu ihnen laufen kannst, und neue Punkte sagt er beim Laufen an.

(WoW: Forever und Retail.) Seit WoW: Forever 1.60.1.70938 (November 2026; Retail 12.1.7 ebenso) hält das Spiel die Namen der Minikarten-Punkte vor Addons geheim. WowVision kann den Namen eines Punkts nicht mehr lesen und arbeitet deshalb nach Anwesenheit: Es erfährt, wo ein Punkt ist und welche Aufspür-Art ihn zeigt. Der Name aus dem Spiel wird dir trotzdem vorgesprochen (die Sprachausgabe des Spiels nimmt den geheimen Namen an), aber WowVision kann nicht nach ihm sortieren, vergleichen oder auflisten. Der Scanner ist auf WoW: Forever getestet; auf Retail sollte er genauso arbeiten, wurde dort aber noch nicht ausprobiert.

Den Classic-Clients fehlen die Minikarten-Funktionen, die der Scanner braucht: In Classic Era, The Burning Crusade und Mists of Pandaria antwortet die Scan-Taste "Minikarten-Scanner auf diesem Client nicht verfügbar", und die Laufansagen starten nie.

Hinweis: Die Ansagen des Scanners kommen aus lokalisierten Texten und werden auf einem deutschen Client auf Deutsch gesprochen. Namen von Punkten und Aufspür-Fähigkeiten stammen vom Spiel selbst und erscheinen in der Sprache deines Clients.

## Was er findet

Die Minikarte zeigt nur, was dein Charakter gerade darauf sehen kann. Der Scanner liest genau das, was er findet, hängt also von deinem Aufspüren ab.

- Stadtbewohner, nach Aufspür-Art. Der Scanner schaltet deine Aufspür-Arten der Minikarte gruppenweise an und aus und merkt sich, welche Punkte antworten. So sortiert er die Punkte in diese Arten: Auktionatoren, Bankiers, Kampfmeister, Flugmeister, Händler (Nahrungs-, Munitions-, Reagenzien- und Gifthändler), Gastwirte, Briefkästen, Klassenlehrer, Lehrer (Berufslehrer), Reparieren, Stallmeister und Andere NPCs (Barbiere, Transmogrifizierer, NPCs für Gegenstandsaufwertung). Du bekommst eine Art nur, wenn dein Charakter diese Aufspür-Art hat. Die meisten hat jeder Charakter.
- Unsortiert (Unsorted). Manche Punkte zeigt die Minikarte, egal welches Aufspüren an ist: Questgeber und andere, etwa die Leylinien, die ein Skyborne-Charakter immer sieht. Keine Aufspür-Art sortiert sie, deshalb stehen sie unter Unsortiert. Ihr gesprochener Name aus dem Spiel sagt dir, was jeder ist.
- Niedrigstufige Questgeber. Ist das Aufspüren "niedrigstufige Quests" des Spiels an, werden die Questgeber, die es hinzufügt, als Questgeber einsortiert und als niedrigstufig markiert.
- Sammelpunkte. Solange eine Sammel-Fähigkeit wie Kräuter aufspüren (Find Herbs), Mineralien aufspüren (Find Minerals) oder Schätze aufspüren (Find Treasure) an ist, gilt jeder Punkt, der bei sonst ausgeschaltetem Aufspüren erscheint, als einer ihrer Punkte und wird unter dieser Fähigkeit aufgeführt. Der Scan schaltet diese Fähigkeiten nie selbst, weil das Einschalten einen Zauber wirkt. Mit einer anderen Aufspür-Fähigkeit, zum Beispiel Wildtiere aufspüren, werden ihre Punkte genauso unter dieser Fähigkeit aufgeführt.

Stadt- und Wegpfeile und Questgebiete werden nicht gescannt: Ihre Namen sind ebenfalls geheim, und ein Questgebiet deckt einen großen Teil der Minikarte ab und würde die Punkte darin verbergen.

Der Scanner sieht Punkte bis zur Reichweite der Minikarte: etwa 233 Yards im Freien und 150 Yards in der kleinen Innen-Skala der Minikarte. Ein Punkt ganz am Rand der Minikarte verrät nur seine Richtung, nicht seine Entfernung (die Minikarte heftet ferne Punkte an ihren Rand), deshalb zählt der Scan ihn als weit weg und führt ihn erst auf, wenn du näher bist. Welche Punkte erscheinen, hängt auch davon ab, ob du drinnen bist: Von der Straße aus zeigt die Minikarte keine NPCs in Gebäuden, aus einem Gebäude heraus die NPCs anderer Gebäude, aber nicht die Briefkästen der Straße. Einen Eintrag, der auf die andere Weise gefunden wurde, behält der Scanner und zählt ihn nicht als weg.

Was er nicht kann: Zwei Punkte, die sich auf der Minikarte berühren, können als ein Ort herauskommen, und ein Punkt unter einem anderen Punkt oder auf einem anderen Stockwerk wird vielleicht nicht gefunden. Die Orte stimmen auf wenige Yards, genug, um mit dem Beacon der [Navigation](navigation.md) hinzulaufen.

## Scannen: Strg+Umschalt+F

Drücke Strg+Umschalt+F (Minikarte scannen, Scan Minimap), um einmal zu scannen. Die Belegung lässt sich im Fenster für die Tastenbelegung ändern; siehe [Tastenbelegung](../basics/keybindings.md). Du kannst auch `/wv mscan` tippen.

Du hörst das Ergebnis nach einem Scan von wenigen Sekunden bis etwa einer halben Minute, je nachdem, wie viel um dich herum ist und wie viel davon neu ist; ein langer Scan sagt alle 10 Sekunden "Scanne Minikarte", damit du weißt, dass er noch läuft. Zum Beispiel:

- "Scan fertig, 4 neu: 1 Briefkästen, 1 Gastwirte, 2 Unsortiert"
- "Nichts Neues in der Nähe"

Das Ergebnis zählt nur Einträge, die seit dem letzten Scan neu sind. Sind Einträge auf deiner Liste nicht mehr da (ein Kraut, das jemand gepflückt hat), nennt das Ergebnis zusätzlich, wie viele weg sind, zum Beispiel "Scan fertig, 1 neu: 1 Kräuter aufspüren, 2 weg". Punkte am Rand der Minikarte werden als weit weg angehängt, zum Beispiel "weit weg: 2 Briefkästen". Hast du drinnen gescannt, endet es mit "drinnen, nur dieses Gebäude".

### Bevor du scannst

Ein Scan übernimmt vorübergehend die Minikarte und den Mauszeiger, deshalb müssen einige Dinge stimmen. Sonst verweigert der Scan oder bricht ab:

- Bleib stehen. "Zum Scannen stehen bleiben", wenn du dich bewegst.
- Nicht im Kampf. "Nicht im Kampf".
- Keine Maussteuerung. "Zum Scannen Maussteuerung beenden", wenn du mit der Maus steuerst.
- Schließe jedes Fenster. Der Mauszeiger muss über der Spielwelt ruhen, nicht über einem Fenster. Standardmäßig bewegt der Scan den Mauszeiger selbst in die Bildschirmmitte (siehe Mauszeiger vor dem Scan zentrieren), deshalb blockiert jedes Fenster, das in der Bildschirmmitte offen ist, ihn. Die Meldung nennt das Fenster, das im Weg ist: "Scan abgebrochen, Fenster: " gefolgt vom Namen des Fensters. Schließe das Fenster mit Esc und scanne erneut.
- Sei an einem Ort mit Position. "Hier keine Position" erscheint an Orten, an denen das Spiel dich nicht orten kann, zum Beispiel in manchen Instanzen.
- Nichts am Mauszeiger. Solange ein Zauber darauf wartet, auf dem Boden platziert zu werden, etwas am Mauszeiger hängt oder eine Maustaste gedrückt ist, startet der Scan nicht: "Scan abgebrochen, Zielauswahl" oder "Scan abgebrochen, Maus".

Sobald ein Scan läuft, bewege dich nicht, drehe dich nicht, benutze die Maus nicht und gehe nicht in einen Kampf, bis er fertig ist. Jedes davon bricht ihn ab, mit "Scan abgebrochen, bewegt", "Scan abgebrochen, gedreht", "Scan abgebrochen, Maus", "Scan abgebrochen, Maussteuerung" oder "Scan abgebrochen, Kampf". ("Gedreht" kann nur vorkommen, wenn die Spieloption zum Drehen der Minikarte, englisch Rotate Minimap, an ist.) Nichts Halbfertiges wird behalten, scanne also einfach erneut. Drückst du die Taste während eines laufenden Scans, hörst du "Scan läuft bereits".

Während er läuft, schaltet der Scan kurz deine Aufspür-Arten an und aus und verschiebt und verkleinert die Minikarte, danach stellt er alles wieder her. Währenddessen nimmt die Minikarte keine Klicks an (ein Klick würde die Stelle für deine Gruppe markieren), und ihr Tooltip bleibt verborgen. Questgebiet-Ansagen sind stummgeschaltet, bis er fertig ist. Ist eine Aufspür-Art nicht zurückgekommen, sagt WowVision es dir: "Aufspüren nicht wiederhergestellt" gefolgt von ihrem Namen. Schalte sie im [Scanner](scanner.md) unter Verfolgung wieder ein.

Geht innerhalb des Scans etwas schief, hörst du "Minikarten-Scan fehlgeschlagen".

### Wohin die Ergebnisse gehen

Scan-Ergebnisse werden nicht einzeln gesprochen. Sie gehen in den [Scanner](scanner.md) (F9) und bleiben dort, bis du dich ausloggst oder `/reload` tippst. Jeder Eintrag heißt nach seiner Art und hat eine Position auf wenige Yards genau. Unsortierte Punkte und Sammelpunkte spricht die Liste stattdessen mit ihrem Namen aus dem Spiel, etwa dem eigenen Namen des Questgebers. In welcher Kategorie ein Eintrag landet:

| Art | Wo du sie im Scanner findest |
|-----|------------------------------|
| Niedrigstufige Questgeber | Quests, In der Nähe; und NPCs, Questgeber |
| Auktionatoren, Bankiers, Kampfmeister, Flugmeister, Händler, Gastwirte, Briefkästen, Klassenlehrer, Lehrer, Reparieren, Stallmeister, Andere NPCs | NPCs, unter dem Namen der Art |
| Sammelpunkte und andere Aufspür-Fähigkeiten | Sammeln, unter der Fähigkeit |
| Unsortiert | Unsortiert |

Jeder so gefundene Eintrag ist in der Liste als gesehen markiert und als drinnen, wenn er aus einem Gebäude heraus gefunden wurde. Hat deine Quest-Datenbank (siehe [Quests](quests.md)) einen NPC oder Briefkasten derselben Art im Umkreis von 15 Yards, wird der Datenbankeintrag angezeigt, als gesehen markiert, und der Eintrag des Scanners weggelassen.

Arten, die sich nicht bewegen (Briefkästen und Stadt-NPCs), bleiben für die Sitzung auf der Liste, auch wenn die Minikarte sie nicht mehr zeigt: Von manchen Stellen aus verbirgt sie einen Briefkasten schon in 30 bis 50 Yards (eine andere Ebene der Stadt, ein Dach). Questgeber, Sammelpunkte und unsortierte Punkte entfernt der erste Scan in der Nähe, der sie nicht findet, oder drei Laufprüfungen hintereinander, die sie verfehlen (im kleinen Maßstab einer Stadt entfernt die Laufprüfung nichts).

### Questgeber

Die meisten Questgeber zeigt die Minikarte, egal welches Aufspüren an ist; sie stehen deshalb unter Unsortiert, und du hörst ihren Namen aus dem Spiel. Nur die Questgeber, die das Aufspüren "niedrigstufige Quests" hinzufügt, lassen sich als Questgeber einsortieren; sie stehen als gesehene Questgeber in der Liste, als niedrigstufig markiert. Ob ein Questgeber eine Quest anbietet oder eine abnimmt, lässt sich ohne seinen Namen nicht sagen.

### Echte Namen bei der Ankunft

Ein Eintrag des Scanners trägt nur seine Art, etwa "Bankiers". Kommst du bei ihm an, indem du einem Beacon aus dem Scanner folgst, sieht WowVision sich den NPC an, bei dem du stehst, und nennt seinen echten Namen gefolgt von der Art, zum Beispiel "Olivia Burnside, Bankiers". Der echte Name wird für die Sitzung gemerkt, und Eingabe auf demselben Eintrag spricht ihn später bei der Ankunft erneut.

Das funktioniert nur für NPCs, die das Spiel WowVision lesen lässt: dein Ziel, dein Soft Target und NPCs mit Namensplakette. Das Spiel verbirgt die Namensplaketten freundlicher NPCs standardmäßig. Braucht der Scanner sie, sagt er es dir einmal: "Freundliche NPC-Namensplaketten einschalten, um NPC-Namen zu lernen". Schalte die Option des Spiels für Namensplaketten freundlicher NPCs ein, wenn du echte Namen willst.

### Sammelpunkte

Kräuter, Erz und Schätze erscheinen nur als Punkte, solange die passende Aufspür-Fähigkeit an ist: Kräuter aufspüren, Mineralien aufspüren oder Schätze aufspüren. Schalte sie selbst ein, entweder über den Aufspür-Knopf der Minikarte im Spiel oder im [Scanner](scanner.md) unter Verfolgung, Minimap-Verfolgung. Der Scan schaltet diese Fähigkeiten nie für dich ein, weil das Einschalten einen Zauber wirkt.

Solange eine solche Fähigkeit an ist, gilt jeder Punkt, der bei sonst ausgeschaltetem Aufspüren erscheint, als einer ihrer Punkte, und der Scanner führt sie in der Kategorie Sammeln unter dem Namen der Fähigkeit auf (zum Beispiel "Kräuter aufspüren"). Welches Kraut oder Erz es ist, hörst du am Namen aus dem Spiel in der Laufansage; die Liste kann sie nicht unterscheiden. Questgeber stehen dann zwischen den Sammelpunkten, weil die Minikarte sie bei jedem Aufspüren zeigt.

## Laufansagen

Während du gehst, läufst oder fliegst, prüft WowVision alle paar Sekunden die Minikarte mit den Aufspür-Arten, die du selbst eingeschaltet hast, und sagt Punkte an, die in den Listen des Scanners neu sind. So hörst du ein Kraut, einen Briefkasten oder einen Questgeber auftauchen, während du unterwegs bist. Es ist standardmäßig eingeschaltet.

Jede Ansage ist der Name des Punkts aus dem Spiel, danach seine Art, wo der Name sie nicht schon sagt. Briefkästen, Sammelpunkte und unsortierte Punkte werden nur mit ihrem Namen gesprochen. Beispiele:

- "Friedensblume" (ein Kraut, solange Kräuter aufspüren an ist)
- "Olivia Burnside, Bankiers"
- "Marschall McBride" (ein Questgeber, unsortiert)

Jeder Punkt wird einmal pro Sitzung gesprochen: Die Listen des Scanners behalten ihn, sodass Weggehen und Zurückkommen still bleibt. Ein Punkt ganz am Rand der Minikarte wird erst gesprochen, wenn er innerhalb erscheint, weil dort nur seine Richtung bekannt ist.

Die Prüfung läuft weiter, während du stehst, also wird auch ein Punkt angesagt, der in Reichweite kommt, während du an einer Kreuzung oder bei einem Händler wartest. Nach einer Minute Stehen, in der nichts neu dazukam, verschwand oder sich verschob, pausiert sie, bis du dich wieder bewegst.

Ein Punkt, der beim Laufen gefunden wird, ist nur ungefähr platziert, manchmal 10 oder 15 Yards daneben. Während du stehst oder wenn du scannst, sieht der Scanner sich solche Punkte noch einmal an und setzt sie an ihre genaue Stelle. Das geschieht still.

Wirst du zu einem Punkt geführt (ein Beacon aus dem Scanner) und verschwindet dieser Punkt von der Minikarte, während du noch unterwegs bist, hörst du seinen Namen und "weg", zum Beispiel "Friedensblume, weg": Höchstwahrscheinlich hat ihn jemand anderes gesammelt. Der Beacon läuft weiter; du entscheidest, ob du umkehrst.

Die Ansagen ändern dein Aufspüren nur für die Dauer der Prüfung und stellen danach alles wieder her. Sie werden übersprungen, solange du stehst, im Kampf bist, mit der Maus steuerst, ein Scan läuft oder ein Fenster unter dem Mauszeiger liegt. Beim ersten Mal in einer Sitzung wird der Mauszeiger außerdem in die Bildschirmmitte bewegt (siehe Mauszeiger vor dem Scan zentrieren).

Die Ansagen benutzen eine eigene Spielstimme, Stimme 0, sofern du keine andere wählst, und nicht die Stimme deines Screenreaders. Screenreader brechen ihre eigene Sprache bei jedem Tastendruck ab, was die Ansagen beim Gehen zerhacken würde. Ändere die Stimme in den Alarmeinstellungen unten.

## Einstellungen

Öffne das WowVision-Menü, dann Minikarten-Scanner. Siehe [Das WowVision-Menü und die Einstellungen](../basics/menu-and-settings.md), wie Einstellungen funktionieren.

| Einstellung | Standard | Was sie tut |
|-------------|----------|-------------|
| Verfolgte Punkte beim Laufen ansagen (Announce Tracked Dots While Walking) | An | Spricht neue Punkte, während du dich bewegst. Schalte es aus, um nur auf Anforderung zu scannen. |
| Mauszeiger vor dem Scan zentrieren (Centre Mouse Cursor Before Scanning) | An | Vor einem Scan und vor der ersten Laufprüfung einer Sitzung wird der Mauszeiger des Spiels für eine Zehntelsekunde in die Bildschirmmitte bewegt, damit die Minikarte darunter gelesen werden kann. Schalte es nur aus, wenn du den Mauszeiger immer selbst in der Mitte hältst. Liegt der Mauszeiger nicht über der Spielwelt, schlägt der Scan mit "Fenster" fehl. |
| Neuer Minikarten-Punkt (New Minimap Dot Alert) | siehe unten | Der Alarm, der die Laufansagen spricht. |

### Neuer Minikarten-Punkt

Das ist ein Standardalarm von WowVision; siehe [Alarme](../basics/alerts.md), wie Alarmeinstellungen funktionieren. Öffne ihn aus den Einstellungen des Minikarten-Scanners.

| Einstellung | Standard | Was sie tut |
|-------------|----------|-------------|
| Aktiviert | An | Schaltet alle Laufansagen ein oder aus. |
| TTS-Alarm, Aktiviert | An | Spricht den Namen mit einer Sprachausgabe-Stimme. |
| TTS-Alarm, Stimme | Spielstimme 0 | Welche Spielstimme spricht. Sie folgt nicht deiner Einstellung Sprachstimme. Die erste Stimme hat die Nummer 0. |
| Soundalarm, Aktiviert | Aus | Spielt für jeden neuen Punkt einen Ton. |
| Soundalarm, Sound | keiner | Der Ton, der gespielt wird. Wähle einen, bevor du die Ausgabe einschaltest, sonst wird nichts gespielt. |

Derselbe Text wird in beiden Fällen gesprochen. Die Ergebnismeldungen des Scans ("Scan fertig ...") gehören nicht zu diesem Alarm. Sie werden wie jede andere WowVision-Meldung mit deiner normalen Sprachstimme gesprochen.

## Beispiel: die Kräuter um dich herum finden

1. Öffne den Scanner mit F9, gehe zur Kategorie Verfolgung, öffne Minimap-Verfolgung und schalte Kräuter aufspüren mit Eingabe ein. Schließe den Scanner mit Esc. (Ein Kräuterkundiger kann auch den Aufspür-Knopf des Spiels benutzen.)
2. Bleib stehen und drücke Strg+Umschalt+F. Nach einer Weile hörst du zum Beispiel "Scan fertig, 3 neu: 3 Kräuter aufspüren".
3. Drücke F9 und öffne die Kategorie Sammeln, dann Kräuter aufspüren. Jeder Punkt wird mit Entfernung und Richtung aufgeführt, zum Beispiel "Kräuter aufspüren, gesehen, 85 Meter, voraus links".
4. Drücke Eingabe auf einem. Das [Navigationsfenster](navigation.md) öffnet sich, auf den Punkt ausgerichtet.
5. Geh los. Jedes weitere Kraut, das in Reichweite kommt, wird mit seinem Namen angesagt: "Silberblatt". Pflückt jemand das Kraut, zu dem du unterwegs bist, hörst du "Friedensblume, weg".
6. Scanne nach dem Pflücken des Krauts erneut. Das Ergebnis lautet "Nichts Neues in der Nähe, 1 weg" oder ähnlich, und der Punkt verschwindet aus der Liste.

## Beispiel: eine Stadt in einem neuen Gebiet

1. Komm in einer Stadt an und bleib stehen. Drücke Strg+Umschalt+F.
2. Nach einer Weile hörst du etwa "Scan fertig, 9 neu: 1 Gastwirte, 1 Flugmeister, 1 Briefkästen, 6 Unsortiert".
3. Drücke F9, öffne NPCs und wähle die Art, die du brauchst, oder öffne Unsortiert für die Punkte, die bei jedem Aufspüren erscheinen (meist Questgeber). Drücke Eingabe auf einem, um dorthin zu gehen; bei der Ankunft hörst du den echten Namen des NPCs.

## Diagnosebefehle

Du brauchst diese nur für Fehlerberichte.

| Befehl | Was er tut |
|--------|------------|
| `/wv mscan` | Dasselbe wie Strg+Umschalt+F. |
| `/wv mscan list` | Öffnet ein kopierbares Fenster, das jeden gesehenen Eintrag mit Kategorie, Entfernung und Kartenposition auflistet. |
| `/wv mscan clear` | Vergisst jeden gesehenen Eintrag und das Laufgedächtnis. Du hörst "Gesehene Einträge gelöscht". |
| `/wv mscan log` | Zeigt, wie der letzte Scan verlaufen ist, und das Protokoll der Laufansagen. Das Protokoll wird nach `/reload` auch in der Datei der gespeicherten Variablen gesichert. |
| `/wv mscan walk` | Zeigt, was die Laufprüfung gerade im Gedächtnis hat. |
| `/wv mscan raw` | Macht eine unverarbeitete Messung der Minikarte zur Fehlersuche, für den Tag, an dem das Spiel die Benennung der Punkte ändert. Nach /reload steht das Ergebnis in der Datei `WTF\Account\<Account>\SavedVariables\WowVision.lua` (WowVisionDump, minimapRaw), die du einschicken kannst, statt das Fenster zu kopieren. |
| `/wv mscan probe` | Misst den nächsten platzierten Punkt einer Art, die du aufspürst, mindestens 8 Yards entfernt: wie breit er bei mehreren Größen der Minikarte antwortet, nur mit seiner Art an und mit allen Arten an. Das Ergebnis öffnet sich in einem Fenster und wird als WowVisionDump, minimapProbe gespeichert. Jede Frage des Scans und der Laufprüfung wird außerdem gespeichert, als WowVisionDump, minimapTrace, damit sich ein Problem des Scanners hinterher untersuchen lässt. |
| `/wv mscan sku` | Misst die Wege des Scanners, die Minikarte zu lesen, an der Stelle, an der du stehst (dauert etwa eine halbe Minute; bleib stehen): die Reichweite, eine Lesung der verkleinerten Minikarte und die Suche des Scans und der Laufprüfung, jede verglichen mit einer langsamen in voller Größe. Das Ergebnis öffnet sich in einem Fenster und wird als WowVisionDump, minimapSku gespeichert. |

## Verwandte Seiten

- [Scanner](scanner.md), wo die Ergebnisse aufgeführt werden.
- [Navigation und Routen](navigation.md), um zu einem Eintrag zu gehen.
- [Quests](quests.md), wie gesehene Questgeber in die Questlisten kommen.
- [Alarme](../basics/alerts.md) und [Sprache und Ton](../basics/speech.md) für Stimmen.
