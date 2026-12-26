# Laborbuch

Format: Datum · Was getestet · Ergebnis · Mitschnitt-Datei (in `captures/`, gitignored)

## 2026-10-14
- Phase 0 gestartet: Repo angelegt, Tools installiert. Noch keine Tests an der Pumpe.
- Phase 1 Recherche: Protokoll durch OpenMinimed geknackt, Pairing lokal ohne Cloud möglich. Siehe docs/internal/landscape.md. Kein Test an der Pumpe.

## Testgerät
- MiniMed 780G, Seriennummer nur in `.env` (`TEST_PUMP_SERIAL`)
- Pumpen-Firmware: **6.23W (18.13.3)**, Stand 2026-10-14

## 2026-10-14 · Mitschnitt 1: Kopplung der offiziellen MiniMed Mobile (iOS)
- **Setup:** iPhone 18 Pro mit MiniMed Mobile (offiziell), PacketLogger über USB am Mac, Testpumpe (FW 6.23W)
- **Mitschnitt:** `captures/2026-10-14_2048_mmm-ios-pairing_pump1.pklg` (20:47:40–20:50:39). Auswertung mit `research/pklg_timeline.sh`. PacketLogger-Zeitstempel sind +2 h verschoben, das Skript korrigiert das.
- **Simons Notizen:** 20:48 Aufnahme gestartet · 20:49 „Mobile xxxxx“ auf der Pumpe angezeigt, Kopplungsanfrage auf dem iPhone bestätigt · 20:50 Kopplung abgeschlossen · danach kommen etwa alle 5 min Daten

### Ergebnisse
1. **Advertising der App** (Extended-Advertising-API, aber Legacy-PDUs, connectable und scannable, Random-Adresse/RPA):
   - Phase 1, vor dem Koppeln: Intervall 181 ms ohne erkennbare Service-UUID (vermutlich App-Start bzw. Apple-Standard)
   - 20:48:25: `0xFE81` + Name „Mobile 179728“, **Intervall 30 ms** (das ist der Reconnect-Modus, die App versucht es zuerst)
   - 20:48:54: Wechsel auf `0xFE82` + „Mobile 179728“, **30 ms** (Kopplungsmodus)
   - Beide UUIDs stehen **im Advertising selbst, nicht im Apple-Overflow-Bereich**. Die App war dabei im Vordergrund.
   - Die Ziffern im Namen sind zufällig bzw. von der App erzeugt (6 Ziffern).
2. **Verbindung:** Die Pumpe verbindet sich als Central, das iPhone hat die Rolle **Peripheral**. Die Pumpe nutzt eine öffentliche Adresse, das iPhone eine RPA. Verbindungsintervall 125 ms, Supervision-Timeout 3 s.
3. **BLE-Kopplung:** **Legacy Pairing** (kein Secure Connections). Die Pumpe hat IO-Capability *NoInputNoOutput*, das iPhone *KeyboardDisplay*. Daraus folgt **Just Works**: iOS zeigt nur einen Bestätigungsdialog. Bonding mit LTK und IRK in beide Richtungen. Die Pumpe fordert das MITM-Flag, bekommt es aber nicht erfüllt. Das deckt sich mit OpenMinimed.
4. **MTU:** Die Pumpe fragt 184 an, iOS antwortet mit 184. **Kein Abbruch** (anders als bei BlueZ ohne Patch). Unter iOS ist kein MTU-Workaround nötig.
5. **✅ iOS-Kernfrage beantwortet: Das iPhone macht auf derselben Verbindung GATT-Discovery als Client** (Read By Group Type, Find Information, Read By Type, Read und Write Requests vom iPhone an die Pumpe). Gleichzeitig bedient es die Pumpe als GATT-Server. Bidirektionales GATT über eine eingehende Verbindung funktioniert also mit öffentlicher CoreBluetooth-API.
6. **Die Pumpe trennt nach etwa 67 s** (20:50:39, Reason 0x13 „Remote User Terminated“). Die App sendet danach sofort Advertising mit `0xFE81` und 30 ms. → Das deutet auf ein **periodisches Verbindungsmodell** hin (Pumpe verbindet, synct, trennt, etwa alle 5 min). Prüfen wir in Mitschnitt 2.

### Offene Fragen für Mitschnitt 2
- Bleibt das Advertising mit `FE81` und 30 ms erhalten, wenn die App im Hintergrund ist bzw. das iPhone gesperrt ist?
- Wie oft verbindet sich die Pumpe? Wie lange dauert eine Sitzung?

## 2026-10-14 · Mitschnitt 2: Reconnect-Verhalten der offiziellen App (iOS)
- **Mitschnitt:** `captures/2026-10-14_2047_mmm-ios-reconnect-tests_pump2.pklg` (20:47–21:37, enthält Mitschnitt 1)
- **Simons Notizen:** A: Werte im 5-Minuten-Takt (20:47, 20:52, …), App im Hintergrund, iPhone gesperrt · B: ab 21:14 Pumpe außer Reichweite · C: 21:23 Bluetooth aus (vorher kurz an/aus), ca. 21:25 an, ca. 21:27 wieder verbunden · D: 21:27 App beendet, ca. 21:33 geöffnet, 21:37 wieder verbunden
- Pumpen-Verbindungen sind über die Medtronic-OUI `00:23:f7` erkennbar bzw. über GATT-Verkehr auf den Medtronic-UUIDs. Andere Handles gehören zu Uhr, AirPods usw.
- ⚠️ PacketLogger hat **nicht alle HCI-Events** aufgezeichnet. Für die Pumpenverbindung `0x0402` fehlen sowohl Connection Complete (ca. 20:51:23) als auch Disconnect (spätestens bei Test C). Aussagen dazu stützen sich auf den ATT-Verkehr.

### Ergebnisse
1. **Dauerhafte Verbindung statt periodischer Verbindungen.** Nach der Kopplung trennt die Pumpe einmal (20:50:39) und verbindet sich nach 44 s erneut (20:51:23, auf `FE81`-Advertising mit 30 ms). Danach **bleibt die Verbindung bestehen**: History-Download 20:51–20:53 (viele Notifications auf *IDD History Data* `…0108`), anschließend kleiner Verkehr jede Minute und Bursts im 5-Minuten-Takt (Sensorwerte). Das gilt auch **mit gesperrtem iPhone und App im Hintergrund** (Test A).
2. **Die App sendet nach dem Verbindungsaufbau kein eigenes Advertising mehr.** Von 20:51:23 bis zum erneuten Öffnen um 21:34 enthält das Advertising-Set 0 nur Apples eigene Nearby- bzw. Continuity-Daten (`0x10…`, `0x0c…`), connectable, 30–270 ms, mit der RPA des iPhones.
3. **🔑 Der Reconnect braucht kein `FE81`.** In Test C verbindet sich die Pumpe um 21:26:29 neu (Encryption per LTK aus dem Bond, MTU 184). Zu diesem Zeitpunkt sendet das iPhone **nur Apple-Advertising ohne Medtronic-UUID**. → Die Pumpe löst die RPA des iPhones über den beim Bonding getauschten **IRK** auf und verbindet sich mit *jedem* connectable Advertising des gebondeten Geräts. Damit ist das **Risiko „Hintergrund-Advertising unter iOS“ weitgehend entschärft**: iOS sendet ohnehin dauerhaft connectable Advertising. `FE81` beschleunigt den Reconnect nur.
4. **Test D (App beendet):** Beim Beenden kappt iOS die Verbindung (21:27:44, Reason 0x16 *Local Host Terminated*). Die Pumpe verbindet sich trotzdem mit dem iPhone (21:29:09, 21:29:39, 21:29:55), weil sie die Apple-Adverts per IRK erkennt. Jede Verbindung bricht nach ca. 7 s ab (Reason 0x08 *Connection Timeout*), weil keine App den GATT-Server bzw. SAKE bedient. Danach zieht sich die Pumpe zurück (Backoff). Nach dem Öffnen (FE81 mit 30 ms ab 21:34:39) wieder verbunden um 21:36:34. **Folge für uns:** Eine beendete App bekommt keine Daten. Das ist bei iOS erwartbar, denn State Restoration greift nach Force-Quit nicht.
5. **Test B (außer Reichweite):** Wegen der fehlenden HCI-Events nicht eindeutig. Auf `0x0402` gibt es bis 21:13 regelmäßigen Verkehr, dann nur wenig (21:17), dann einen Burst um 21:21 (vermutlich Nachladen nach der Rückkehr). → Simon fragen, wann die Pumpe zurück war. Ggf. wiederholen.
6. **MTU:** bei der Erstverbindung und nach Bluetooth an/aus jeweils 184 (von der Pumpe angefragt).

### Folgen für die iOS-App
- Background Modes `bluetooth-peripheral` und `bluetooth-central` plus State Restoration reichen voraussichtlich aus. Die App muss im Hintergrund nur **erreichbar bleiben**, nicht dauerhaft `FE81` senden.
- Nach dem Start der App sollte sie kurz `FE81` mit kurzem Intervall senden (macht MiniMed Mobile genauso, nur im Vordergrund nötig).
- Der GATT-Server (SAKE-Port und DIS) muss immer registriert sein, sobald die App läuft, sonst bricht die Pumpe nach ca. 7 s ab.

## 2026-10-14 – Was die offizielle App auf der Dauerverbindung schreibt (Mitschnitt 2)

Auswertung der Schreibzugriffe des iPhones auf die Pumpe (Link `0x0402`), um unsere Allowlist an der Praxis zu prüfen:

- **CGM RACP:** 9 × `01 06` (Report Stored Records, Last Record), Antwort `06 00 01 01` (Erfolg). Identisch mit OpenMinimed. → In unserer Allowlist.
- **IDD Status Reader CP:** 93 verschlüsselte Schreibzugriffe (5 und 11 Byte, also 2 bzw. 8 Byte Klartext). Die 2-Byte-Variante passt zu den Get-Opcodes ohne Parameter. Die 8-Byte-Variante ist ein Opcode mit Parametern, noch nicht identifiziert (vermutlich aktive Boli). → Nicht in der Allowlist.
- **IDD RACP** (unverschlüsselt): `33 69 0f` (Report Stored Records, Last) und `33 5a 0f <u32> <u32>` (Records im Sequenzbereich). So lädt die App die Historie nach. Kein Delete (`0x3c`) beobachtet. → Für die spätere History-Funktion; derzeit blockiert.
- **CGM Specific Ops CP:** 3 verschlüsselte Zugriffe (Längen passend zu `0x90` Sensordetails und `0x81` Kalibrierkontext). → Blockiert, nicht nötig.
- **Unbekannt:** 5 × 18 Byte auf Handle `0x0081` (`00 2c 00 00 00 06 07 00 01 80 00 02 28 00 03 c8 00 05`, erstes Byte zählt hoch) und 4 × Write Command auf `0x0099` (`28 00 02 00 30 ff 03` usw.). Wahrscheinlich History & Trace bzw. Streaming. Zuordnung zu UUIDs fehlt, weil iOS die GATT-Discovery gecacht hat. → Blockiert.

Folge: Unsere Allowlist ist eine echte Teilmenge dessen, was die offizielle App tut. Neue Befehle nehmen wir nur nach Rückfrage auf.

## 2026-10-14 – Erster Kopplungsversuch: „Gerät nicht kompatibel“

- **Beobachtung (Simon):** Die Pumpe findet „Mobile …“, die Kopplungsanfrage wird auf dem iPhone bestätigt, danach meldet die Pumpe „Gerät nicht kompatibel“.
- **Analyse Mitschnitt 1:** Nach der BLE-Kopplung sucht die Pumpe auf dem iPhone den SAKE-Service (FE82) und den DIS 0x0900. Sie liest **alle** DIS-Werte, bevor sie die SAKE-Notifications abonniert. Die offizielle iOS-App liefert:

  | Merkmal | Wert |
  |---|---|
  | 2A29 Hersteller | `Apple` |
  | 2A24 Modell | Hardware-Kennung, z. B. `iPhone19,2` |
  | 2A25 Seriennummer | `Mobile <Name aus dem Advertising>` |
  | 2A27 Hardware | `iPhone` |
  | 2A26 Firmware | `iOS` |
  | 2A28 Software | App-Version `3.3.0(80)` |
  | 2A23 System ID | 8 × `00` |
  | 2A50 PnP ID | 7 × `00` |
  | 2A2A Zertifikatsliste | leer |

  Die SAKE-Port-Characteristic hat dort die Properties `0x98` (Write, Notify, Extended Properties) mit Deskriptor 0x2900.
- **Unsere erste Version wich ab:** eigene Werte, Seriennummer ohne „Mobile “, Software `0.1.0`, **2A2A fehlte**.
- **Hypothesen:** (a) fehlende 2A2A, (b) Software-Version unter einer Mindestversion, (c) Seriennummer muss zum angezeigten Namen passen.
- **Änderung:** Die DIS-Werte sind jetzt aus Gründen der Interoperabilität identisch zur offiziellen App (Software-Version als Konstante `PumpLink.compatSoftwareRevision`). Jede Leseanfrage der Pumpe wird protokolliert. Die GATT-Tabelle ist versioniert, damit wiederhergestellte alte Services ersetzt werden.
- **Offen:** Die Extended Properties der SAKE-Characteristic kann CoreBluetooth vermutlich nicht nachbilden. Die Android- und Linux-Varianten kommen ohne aus.

## 2026-10-14 – Erster erfolgreicher Betrieb und Hintergrund-Problem

- **Kopplung mit openMinipump klappt** (nach der DIS-Anpassung). Gelesen wurden SG, IOB, Reservoir, Pumpenbatterie, SmartGuard-Status, TIR und Sensorstart. Die Werte sind plausibel und stimmen mit der Pumpe überein.
- **0x0202 „Time Of Sensor Expiration“** liefert 8 Nullbytes + CRC, nicht das dokumentierte u16. Der Sensorablauf wird deshalb aus Sensorstart (0x2AAA) + Session Run Time (0x2AAB, Stunden) berechnet.
- **Hintergrund:** Automatische Aktualisierung blieb aus, manuell ging es. Im Mitschnitt 2 beginnt jeder 5-Minuten-Zyklus mit einer Notification auf GST Battery Level (0x0400) und einer Indication auf IDD Status Changed (0x0101); die offizielle App fragt danach SRCP, Sensorstart und CGM-RACP ab.
- **Maßnahmen:** Beide Signale (und spontane CGM-Messungen) lösen die Abfrage aus, auch wenn die Entschlüsselung scheitert. Hängende Abfragen werden über die Zeit erkannt, da Timer in suspendierten Apps nicht laufen. Die SAKE-Sitzung (Schlüssel, Nonce, Zähler) wird gespeichert und nach einem Neustart der App durch iOS fortgesetzt. Das Protokoll wird zusätzlich in `Application Support/openminipump.log` geschrieben.

## 2026-10-14 – Sitzung, Selbstheilung, Historie

- **Sitzung über App-Neustart:** Nach einem Update setzt die App die gespeicherte SAKE-Sitzung fort; die Pumpe bleibt verbunden, Entschlüsselung läuft weiter (verifiziert).
- **Ohne Sitzung:** Das Neu-Registrieren der eigenen GATT-Dienste lässt die Pumpe die Verbindung nach ~7 s per Timeout trennen und ~25 s später mit neuem Handshake zurückkommen (verifiziert). Ändert nichts an der Pumpe.
- **CGM RACP „≥ Zeit-Offset“** (`01 03 01 <u16>`) beantwortet die 780G mit `06 00 01 04` (Operator not supported). Die Historie muss über die IDD-History (RACP `33 5a 0f <Seq-Bereich>`, wie die offizielle App) geholt werden → nächster Ausbauschritt, braucht den History-Parser.
- **GST Battery Level (0x0400)** ist auf der 780G nur per Notification verfügbar, Lesen liefert „Reading is not permitted“.

## 2026-10-15 – Pumpenhistorie (IDD RACP) läuft

- **Allowlist erweitert** (Simons Freigabe 15.10.): IDD RACP nur „Report Stored Records“ (Last `33 69 0f`, First `33 66 0f`, Bereich `33 5a 0f <u32> <u32>`) und „Report Number“ (`5a 33 0f`). Delete (`3c …`) und Abort (`55`) bleiben blockiert, Tests vorhanden. Den von der Pumpe nicht unterstützten CGM-RACP-Befehl „≥ Offset“ wieder entfernt.
- **Ablauf:** Letzten Eintrag holen (liefert die neueste Sequenznummer), dann Bereiche in 200er-Blöcken. Erste Synchronisation: 2000 Einträge (~2 Tage, 13.10. 03:01 bis 15.10.), Dauer ~2,5 min im Vordergrund.
- **Zeit:** Relative Offsets (Sekunden) zählen ab dem letzten „NGP Reference Time“-Ereignis (Pumpenuhr, Ortszeit). Plausibilitätsprüfung: Mahlzeiten mit Bolus kurz danach, tägliche Pause um 07:47; passt zu Simons Tagesablauf.
- **Ergebnis:** 395 Behandlungen (291 Auto-Basal-Mikroboli, 108 Boli, 12 KH, 24 Basaländerungen, 3 Pausen/Fortsetzungen), 257 Sensorwerte nachgetragen. Upload zu Nightscout: 288 Werte, 109 Behandlungen.
- **Offen:** Ein 200er-Block fehlte (1800 von 2000). Die vielen kleinen Boli (0,3–0,8 IE) sind SmartGuard-Autokorrekturen; sie lassen sich über „Bolus Programmed P2“ (Aktivierungsart) von manuellen Boli unterscheiden, das ist noch nicht ausgewertet.
- **Nightscout-Historie** nachladen: 284 Werte gelesen, 274 neu (`/api/v1/entries/sgv.json` mit `find[date][$gte]`).

## 2026-10-15 – Bolus-Einstufung

- „Bolus Delivered P2“ (0x0096) folgt direkt auf P1 (Sequenz +1) und enthält die Aktivierungsart. 0x5A („commanded“) sind die SmartGuard-Autokorrekturen.
- Ergebnis für ~2,5 Tage: 14 manuelle/Bolusrechner-Boli, 95 Autokorrekturen. Das passt zu den Mahlzeiten.
- Nightscout aktualisiert vorhandene Treatments beim erneuten Hochladen (Upsert über `created_at` + `eventType`). Die neu eingestuften Autokorrekturen tragen dort jetzt `automatic: true`.

## 2026-10-15 – Verbindungsabbruch durch eigene Verbindungsanfragen (Bug)

- **Symptom:** Nach dem Update „Sitzung fortsetzen“ verband die Pumpe nicht mehr. Im App-Log: „GATT-Client verbunden“ ohne SAKE-Abo, Trennung nach 30 s, später „Encryption is insufficient“ beim Lesen von IDD Status.
- **Ursache:** Die App rief `centralManager.connect(pump)` beim Fortsetzen ohne Verbindung und nach jeder Trennung auf. Damit baut das iPhone als Central eine **zweite Verbindung** zur Pumpe auf. Diese ist nicht über die Kopplung verschlüsselt (die Pumpe ist im Bond der Central). Die Pumpe startet dort kein SAKE, und durch die ständigen Versuche kommt ihre eigene Neuverbindung nicht zustande.
- **Fix (53191ce):** Die App initiiert nie eine Verbindung zur Pumpe. Sie hängt sich nur nach dem SAKE-Handshake an die Verbindung der Pumpe (`retrievePeripherals` + `connect` auf den bestehenden Link). Einmaliges Aufräumen: hängende Anfrage abbrechen, Dienste neu registrieren.
- **Folge:** Die Kopplung war danach weg. Simon fand die Pumpe nicht mehr in den iOS-Bluetooth-Geräten. Vermutlich hat iOS oder die Pumpe den Bond nach den unverschlüsselten Versuchen verworfen.
- **Lösung:** Simon hat um 01:07 neu gekoppelt. Um 01:08 Handshake, Werte, History und Nightscout laufen wieder. Lehre: Niemals vom iPhone aus eine Verbindung zur Pumpe initiieren.

## 2026-10-15 – Entitlements und Widgets (Korrektur)

- Die Aussage, dass App Group und zeitkritische Mitteilungen mit dem kostenlosen Team funktionieren, war **falsch**. XcodeGen schreibt bei `entitlements: path:` ohne `properties` eine leere Datei. Der Build war deshalb ohne diese Berechtigungen erfolgreich.
- Mit korrekt gesetzten Berechtigungen meldet `xcodebuild` „No Accounts“ und „Profile doesn't include the App Groups capability“. Ein neues Profil gibt es nur über Xcode mit angemeldetem Account. Offen: Kann das persönliche Team App Groups überhaupt?
- **Lösung bis dahin:** Die Berechtigungen sind über die xcconfig schaltbar. Widgets lesen ohne App Group vom lokalen Server der App. Die Live Activity braucht keine App Group, die App aktualisiert sie direkt per ActivityKit.
- Simulator: Live Activity startet („Live-Aktivität gestartet“); die Dynamic Island wird breiter, ihr Inhalt erscheint im Simulator-Screenshot aber nicht.

## 2026-10-18 – Android-Version (ohne Pumpe)

- **Kein Hardwaretest.** Gebaut und getestet im Cloud-Container (kein Android-Gerät, kein Emulator).
- `core/MiniMedKitKotlin`: alle Swift-Testvektoren portiert. Der Server reproduziert den echten 780G-Handshake byte-genau (Schlüssel-DB aus `_vendor/keys`, von der OpenMinimed-Seite).
- **Android-spezifische Annahmen**, die beim ersten Test geprüft werden müssen:
  - **Advertising:** Android setzt den Local Name nur über den Adapternamen. „Mobile <6 Ziffern>“ steht deshalb in Herstellerdaten der Firma 0x01F9 (`00 'Mobile …' 00`), so wie es JavaPumpConnector und GlycemicGPT tun. Dazu kommt FE82 im Kopplungsmodus bzw. FE81 zum Wiederverbinden, beides mit LOW_LATENCY.
  - **DIS 0x0900:** gleiche Merkmale wie auf iOS. Werte: `Build.MANUFACTURER`, `Build.MODEL`, `Mobile <Name>`, `Android`, `Android <Version>`, App-Version `3.3.0(80)`, System-ID 8 × 00, PnP 7 × 00, 2A2A leer. JavaPumpConnector kam mit Fantasiewerten durch den Handshake, die fehlende 2A2A war also vermutlich die iOS-Ursache.
  - **GATT-Client:** `connectGatt(autoConnect=false)` nur, solange die Pumpe am GATT-Server verbunden ist (Android nutzt dann den bestehenden Link). Die App baut nie selbst eine Verbindung auf.
  - **Ohne Sitzung nach einem Prozess-Neustart:** Ist die Pumpe nach 20 s ohne SAKE-Abo noch verbunden, trennt die App ihre Seite (`cancelConnection`), damit die Pumpe neu verbindet und einen neuen Handshake startet.

## 2026-11-27 – App hängt nach Wiederverbindung („NoApp“ auf der Pebble)

- **Symptom:** Nach einiger Zeit kommen keine Werte mehr, die Pebble zeigt „NoApp“. Im Log steht nichts mehr. Erst ein komplettes Beenden der App hilft, in den Vordergrund holen reicht nicht.
- **Log (per `devicectl` vom iPhone):** seit 19.11. sechsmal das gleiche Muster.
  1. Die Pumpe trennt sich („SAKE-Abo beendet“ bzw. „Pumpe getrennt: The connection has timed out unexpectedly“).
  2. Später startet iOS die App im Hintergrund neu, mit „Setze gespeicherte Sitzung fort (Pumpe verbunden)“.
  3. Danach: `iddStatus` und `cgmSessionStartTime` lassen sich noch lesen und entschlüsseln. **Alle** Control-Point-Anfragen (SRCP, CGM-RACP, IDD-RACP) laufen in Zeitüberschreitungen. Es kommt keine Benachrichtigung mehr, also auch kein 5-Minuten-Auslöser, und die App wartet für immer.
- **Gegenprobe:** Ohne vorherige Trennung klappt das Fortsetzen (18.11. 07:05, 26.11. 09:33).
- **Schluss:** Eine SAKE-Sitzung überlebt einen Verbindungsabbruch nicht. Nach dem Wiederverbinden erwartet die Pumpe einen neuen Handshake. Einfache Lesezugriffe täuschen eine funktionierende Sitzung vor.
- **Fix:**
  - Beim Ende des SAKE-Abos oder bei einer Trennung wird die gespeicherte Sitzung verworfen.
  - Als Absicherung (falls die Trennung unbemerkt im suspendierten Zustand passiert ist): Nach 3 unbeantworteten Control-Point-Anfragen in Folge wird die Sitzung ebenfalls verworfen. Die App registriert dann ihre GATT-Dienste neu, wie bei einem frischen Start, und die Pumpe startet einen neuen Handshake. Das passiert höchstens alle 10 Minuten.

## 2026-12-26 – Einblicke und genauere Meldungen (kein Test an der Pumpe)

- Quelle: OpenMinimed/PebbleOS (Netze, Meldungs-Unterarten, Status außerhalb des Messbereichs) und unsere eigenen Mitschnitte.
- **Netze gegen die C-Referenz:** `meal_testvec` 324 Vektoren, größte Abweichung 1,9e-6; `cheap_testvec` 2000 Vektoren, größte Abweichung 3e-5.
- **Nicht belegt:** Bedeutung einzelner Unterarten der Meldungen. Unbekannte zeigt die App als „Unterart n (Bedeutung noch nicht bekannt)“, damit wir sie sammeln können.
- **Testlauf hängt manchmal mit „test runner hung before establishing connection“** (Unit-Tests, Simulator iOS 27.2). Die App ist dabei normal gestartet, die Hauptschleife wartet (per `sample` geprüft). Der Test-Runner dockt nur nicht an. Passiert auch, wenn die App vorher beendet wurde; genaue Ursache offen. Abhilfe: Lauf wiederholen.
