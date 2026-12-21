# Οδηγός προεπεξεργασίας αρχείων DS1923 (Windows και macOS)

## 1. Πώς ξεχωρίζεις κάθε αρχείο

Άνοιξε το header μέχρι τη γραμμή `Date/Time,Unit,Value` και ψάξε τη γραμμή `Exported By:  OneWireViewer-macOS`.

Αν λείπει, το αρχείο προέρχεται από το παλιό Windows OneWireViewer. Αν υπάρχει, προέρχεται από τη macOS εφαρμογή και ακριβώς από κάτω γράφει με `true` ή `false` ποιες διορθώσεις έχουν ήδη εφαρμοστεί.

## 2. Αρχεία θερμοκρασίας (`TEMP`)

Και στα Windows και στο macOS, τα αρχεία θερμοκρασίας έχουν ήδη την εργοστασιακή βαθμονόμηση (Page 18). Δεν χρειάζονται επιπλέον βαθμονόμηση στην ανάλυση.

## 3. Αρχεία υγρασίας (`HUM`)

Στα παλιά Windows αρχεία έχει γίνει μόνο η εργοστασιακή βαθμονόμηση (Page 18). Λείπουν η αντιστάθμιση θερμοκρασίας, η διόρθωση saturation drift και ο περιορισμός στο 0% έως 100%.

Στα νέα macOS αρχεία διάβασε τις 4 γραμμές του header (`Factory Humidity Calibration (Page 18)`, `Temperature Compensated Humidity`, `Saturation Drift Compensated`, `Limit Humidity to 0-100%`) και εφάρμοσε μόνο όσα βήματα είναι `false`. Αν όλα είναι `true`, το αρχείο είναι έτοιμο.

## 4. Σειρά βημάτων για όσα `HUM` αρχεία δεν είναι πλήρως βαθμονομημένα

1. Έλεγχος αρνητικών τιμών (QC): Πριν από οποιοδήποτε clamp, εντόπισε τιμές κάτω από `0 %RH` (στα αρχεία του καλοκαιριού 2026 φτάνουν έως `-34.94%`). Αυτές αντιστοιχούν σε `0x00` raw reading από υγρασία ή σφάλμα αισθητήρα. Σημείωσέ τες ως `NaN` ή άκυρες και μην τις μετατρέψεις σε `0%`.
2. Αντιστάθμιση θερμοκρασίας (`DS1923.pdf`, σελ. 50): Ζευγάρωσε κάθε χρονική στιγμή του `HUM` αρχείου με τη θερμοκρασία $T$ (°C) από το αντίστοιχο `TEMP` αρχείο και υπολόγισε:

$$H_{T\text{corr}} = \frac{H_{\text{corr}}}{1.0546 - 0.00216 \cdot T}$$

3. Διόρθωση saturation drift (`DS1923.pdf`, σελ. 51 και 52): Πάνω στη χρονοσειρά $H_{T\text{corr}}$, εφάρμοσε τον αλγόριθμο saturation drift χρησιμοποιώντας το `Sample Rate` από το header (π.χ. `600 second(s)`) για τα διαστήματα όπου η υγρασία ξεπερνά το `70 %RH`.
4. Περιορισμός ορίων (clamp): Στο τέλος, περιόρισε τις έγκυρες τιμές στο διάστημα `[0%, 100%]`.

## 5. Πού θα επιβεβαιώσεις ακριβώς τους τύπους όταν γράψεις τον κώδικα

- Κώδικας υλοποίησης: `Sources/OneWireCore/Math/DS1923Calibration.swift` (`correctHumidity`, `temperatureCompensateHumidity`, `applySaturationDriftAndClamp`).
- Αριθμητικά παραδείγματα επαλήθευσης (golden test vectors από το datasheet): `Tests/OneWireCoreTests/DS1923CalibrationTests.swift` (`testHumiditySoftwareCorrectionDatasheetExamplePage50`, `testTemperatureCompensationDatasheetVectorPage51`, `testSaturationDriftCompensationDatasheetExamplePage52`, `testClamp0To100Toggle`).
- Επίσημο datasheet: `docs/datasheets/DS1923_Hygrochron_Datasheet.pdf` (σελ. 48 έως 52).
