# Οδηγός προεπεξεργασίας αρχείων DS1923 (Windows και macOS)

## 1. Πώς ξεχωρίζεις κάθε αρχείο

Άνοιξε το header μέχρι τη γραμμή `Date/Time,Unit,Value` και ψάξε τη γραμμή `Exported By:` (π.χ. `Exported By:  FAME Hygrochron (macOS)`, `FAME Hygrochron Classic (macOS)`, ή παλαιότερα `OneWireViewer-macOS`).

Αν λείπει, το αρχείο προέρχεται από το παλιό Windows OneWireViewer. Αν υπάρχει, προέρχεται από τη macOS εφαρμογή και ακριβώς από κάτω γράφει με `true` ή `false` ποιες διορθώσεις έχουν ήδη εφαρμοστεί.

## 2. Αρχεία θερμοκρασίας (`TEMP`)

Και στα Windows και στο macOS, τα αρχεία θερμοκρασίας έχουν ήδη την εργοστασιακή βαθμονόμηση (Page 18). Δεν χρειάζονται επιπλέον βαθμονόμηση στην ανάλυση.

## 3. Αρχεία υγρασίας (`HUM`)

Στα παλιά Windows αρχεία έχει γίνει μόνο η εργοστασιακή βαθμονόμηση (Page 18). Λείπουν η αντιστάθμιση θερμοκρασίας, η διόρθωση saturation drift και ο περιορισμός στο 0% έως 100%.

Στα νέα macOS αρχεία όλα τα 4 στάδια (Page 18, αντιστάθμιση θερμοκρασίας, saturation drift και clamp άνω του 100%) είναι ενεργοποιημένα από προεπιλογή. Διάβασε τις 4 γραμμές του header (`Factory Humidity Calibration (Page 18)`, `Temperature Compensated Humidity`, `Saturation Drift Compensated`, `Limit Humidity to 0-100%`) και εφάρμοσε μόνο όσα βήματα είναι `false`. Αν όλα είναι `true`, το αρχείο είναι έτοιμο.

Επιπλέον, τα macOS `HUM` και `Combined` CSV περιλαμβάνουν στήλη `QC_Flag` (ή `RH_QC_Flag`) με τιμές:
- `OK`: έγκυρη μέτρηση (`0%` έως `100%`).
- `CLAMPED_OVER_100`: τιμή άνω του `100%` που περιορίστηκε στο `100`.
- `INVALID_BELOW_0`: τιμή κάτω του `0%` (βλάβη αισθητήρα ή υγρασία), η οποία αφήνεται κενή (`NaN`) αντί να μετατραπεί σε `0`.

## 4. Σειρά βημάτων για όσα `HUM` αρχεία δεν είναι πλήρως βαθμονομημένα

1. Έλεγχος αρνητικών τιμών (QC): Πριν από οποιοδήποτε clamp, εντόπισε τιμές κάτω από `0 %RH` (στα αρχεία του καλοκαιριού 2026 φτάνουν έως `-34.94%`). Αυτές αντιστοιχούν σε `0x00` raw reading από υγρασία ή σφάλμα αισθητήρα. Σημείωσέ τες ως `NaN` ή άκυρες και μην τις μετατρέψεις σε `0%`.
2. Αντιστάθμιση θερμοκρασίας (`DS1923.pdf`, σελ. 51): Ζευγάρωσε κάθε χρονική στιγμή του `HUM` αρχείου με τη θερμοκρασία $T$ (°C) από το αντίστοιχο `TEMP` αρχείο και υπολόγισε:

$$H_{T\text{corr}} = \frac{H_{\text{corr}} \cdot K + \alpha \cdot \Delta T - \beta \cdot \Delta T^2}{K + \gamma \cdot \Delta T - \delta \cdot \Delta T^2}$$

όπου $\Delta T = T - 25$, $K = 0.0307$, $\alpha = 0.0035$, $\beta = 0.000043$, $\gamma = 0.00001$ (για $T > 15^\circ\text{C}$) ή $-0.00005$ (για $T \le 15^\circ\text{C}$), και $\delta = 0.000002$.

3. Διόρθωση saturation drift (`DS1923.pdf`, σελ. 51 και 52): Πάνω στη χρονοσειρά $H_{T\text{corr}}$, εφάρμοσε τον αλγόριθμο saturation drift χρησιμοποιώντας το `Sample Rate` από το header (π.χ. `600 second(s)`) για τα διαστήματα όπου η υγρασία ξεπερνά το `70 %RH`.
4. Περιορισμός ορίων (clamp): Στο τέλος, περιόρισε τις έγκυρες τιμές στο διάστημα `[0%, 100%]`.

## 5. Ημερομηνίες και ώρες (`Date/Time`)

Στα 206 παλιά Windows CSV του καλοκαιριού 2026 η στήλη `Date/Time` έχει 3 διαφορετικά formats ανάλογα με τις ρυθμίσεις του υπολογιστή που έκανε το export:
- `dd/MM/yy` με 2-ψήφιο έτος (π.χ. `20/05/26 6:34:01 AM`), όπου το `02/06/26` μπερδεύεται εύκολα με έτος 2002 ή Φεβρουάριο.
- Αμερικάνικο `M/d/yy` με ανάποδα μήνα και ημέρα (16 αρχεία, π.χ. `7/13/26 10:26:01 PM`).
- `d/M/yyyy` με ελληνικά `πμ` και `μμ` σε κωδικοποίηση Windows-1253 (72 αρχεία), τα οποία χαλάνε αν διαβαστούν ως UTF-8.

Για τα παλιά Windows CSV, αγνόησε τη στήλη `Date/Time` και υπολόγισε το timestamp κάθε γραμμής `i` (ξεκινώντας από `0`) ως `First Sample Timestamp + i * Sample Rate`. Το `First Sample Timestamp` στο header είναι πάντα αγγλικό ASCII με 4-ψήφιο έτος και 24ωρη ώρα (π.χ. `Wed Jun 03 18:01:01 EEST 2026`), και το πλήθος των γραμμών πρέπει να συμφωνεί με το `Mission Sample Count`.

Όλα τα νέα macOS CSV (`TEMP`, `HUM` και `Combined`) έχουν ενιαία δομή (`Key:  Value`, κενή γραμμή, γραμμή στηλών που ξεκινάει με `Date/Time,`), καθαρό UTF-8, 24ωρη ώρα και format `yyyy-MM-dd HH:mm:ss`, το οποίο αναγράφεται και στη γραμμή `Date/Time Format:` του header.

## 6. Πού θα επιβεβαιώσεις ακριβώς τους τύπους όταν γράψεις τον κώδικα

- Κώδικας υλοποίησης: `Sources/OneWireCore/Math/DS1923Calibration.swift` (`correctHumidity`, `temperatureCompensateHumidity`, `applySaturationDriftAndClamp`).
- Αριθμητικά παραδείγματα επαλήθευσης (golden test vectors από το datasheet): `Tests/OneWireCoreTests/DS1923CalibrationTests.swift` (`testHumiditySoftwareCorrectionDatasheetExamplePage50`, `testTemperatureCompensationDatasheetVectorPage51`, `testSaturationDriftCompensationDatasheetExamplePage52`, `testClamp0To100Toggle`).
- Επίσημο datasheet: `docs/datasheets/DS1923_Hygrochron_Datasheet.pdf` (σελ. 48 έως 52).
