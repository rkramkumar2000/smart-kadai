# Smart Kadai

A simple, fast billing and shop app for Tamil Nadu grocery shops. The Windows
desktop app comes first; Android follows from the same Flutter code.

## What works now

- **Product catalogue**: product ID, English, Tamil and Tanglish names,
  category, brand, description, barcode, purchase and selling price, minimum
  stock, status, created and updated dates.
- **Variants**: one product sold in many sizes (Groundnut 250 GRAM, 500 GRAM,
  1 KG, 5 KG, 10 KG; Hamam Soap 1 PIECE, 1 BOX).
- **Units**: KG, GRAM, LITRE, ML, PIECE, PACKET, BOX, DOZEN, BAG. Fixed
  conversions (1 KG = 1000 GRAM) are automatic; for BOX, PACKET and BAG the
  owner enters how many stock units one holds. Selling 250 GRAM of a product
  stocked in KG lowers stock by 0.25 KG.
- **Voice billing parser and matcher** for Tamil, English, Tanglish and mixed
  speech: `ரெண்டு கடலை மிட்டாய்`, `Two Hamam soap`, `அஞ்சு சாக்லேட்`,
  `Oru kilo kadalai`, `அரை கிலோ கடலை`, `Two packet chocolate`. Handles several
  items in one breath, quantity before or after the name, short names,
  spelling and pronunciation differences, and filler words. Unsure matches are
  shown for confirmation, and every correction is learned.
- **Billing screen**: speak (through Chrome, below), type, scan a barcode
  (USB scanners type into the search box), or tap quick items. Shows what was heard, the matched product,
  size, quantity and price, with manual correction. Cash, UPI or credit saves
  the bill and lowers stock.
- **Login**: the owner sets a 4-digit PIN on first run. Staff logins can bill
  and see stock, but not profit, prices, purchases, reports or settings.
  Five wrong PINs lock the login for 30 seconds. The lock button returns to
  the PIN screen.
- **Stock**: levels, low and out-of-stock alerts (badge in the menu), stock
  value, corrections with a reason, history per product, and an order list
  sent on WhatsApp.
- **Purchases**: suppliers and what the shop owes them, payments, supplier
  bills typed in or read from a photo or PDF. Saving raises stock and updates
  the cost price including GST.
- **Reading bill photos**: uses Claude (Anthropic API, key in Settings). The
  owner checks every line before saving.
- **Reports**: today, last 7 days, this month, last month. Sales, profit, purchases,
  supplier dues, sales by day, payment split, best sellers. Sales and purchase
  lines export to Excel (CSV with Tamil names).
- **Bill printing**: 58 mm or 80 mm thermal roll, or A5, through the Windows
  print dialog. Optional print on every bill.
- **Settings**: shop details on the bill, UPI ID, printer, logins, AI key,
  backup.
- **Import products from Excel**: download the sample sheet, fill one row per
  size, and import .xlsx or CSV. Same English name updates the product.
- **Credit book (kadan)**: customers, what each owes, credit bills, money
  received, account history and WhatsApp reminders.
- **Billing extras**: customer on the bill (F4), discount in rupees or %
  (F6), hold a bill and serve the next customer (F8), UPI QR with the bill
  amount, and the bill sent to the customer on WhatsApp.
- **Expenses**: rent, electricity, salary and more, so Reports show real
  profit.
- **Past bills** (F9 on the billing screen): print a bill again, send it
  on WhatsApp, or (owner) cancel it. Cancelling puts the stock back, takes
  a credit bill off the customer's account, and leaves it out of Reports.
- **Held bills are saved**, so they come back after the app is closed.
- **Stock warning** on the bill when it needs more than the shop has, and
  **Count stock** on the Stock screen to type opening stock or a stock
  count for every product on one page.
- **Today's summary on WhatsApp** from Reports: bills, sales by cash, UPI
  and credit, credit received, expenses and (owner) profit.
- **Forgot PIN?** The owner gets an 8-digit PIN reset key when the app is
  set up (and can make a new one in Settings > Logins). With it, "Forgot
  PIN?" on the login screen sets a new owner PIN. Staff PINs are changed
  by the owner in Settings.
- **GST** (Settings > GST): Off, Regular or Composition. Prices stay
  GST-inclusive.
  - Regular: set the shop GSTIN in Settings and each product's GST % (0, 5,
    18 or 40) and HSN in the product form or the Excel sheet (columns
    "GST %" and "HSN"). Bills print as simple bills. When a customer asks,
    press **GST bill** (F7) on the billing screen to print a tax invoice
    with their name and GSTIN, HSN, GST % and CGST/SGST. GST from every
    sale is counted in Reports (by rate, with GST paid on purchases) and
    exported with **GST to Excel** for filing.
  - Composition: bills print as "Bill of supply" with the composition
    note, and Reports show the turnover for the quarter.
  - Off: bills and reports stay as before.
- Voice: say "ok" between items: "ok hamam 1 packet ok salt 1 kg".
- Offline local SQLite database on the PC.

## Bill printer (TVS and other thermal printers)

The PC prints through the printer's Windows driver, so any thermal printer
with a Windows driver works: TVS RP 3160 Gold, RP 3200, RP 3230, Epson,
Retsol and others.

1. Install the TVS driver from tvs-e.in and print its self-test page from
   Windows (Settings > Printers > Print test page).
2. In the driver's Printing preferences, choose the roll paper size (80 mm
   or 58 mm). If it offers a long receipt size such as 80 x 3276 mm and
   "cut at end of document", use those so each bill is cut right after
   its last line instead of after a full page.
3. In Smart Kadai: Settings > Bill printing, pick 80 mm or 58 mm roll, pick
   the printer under **Bill printer**, and press **Print a test bill**.
   With a bill printer chosen, bills print with one touch and no print
   window. Turn on "Print every bill when it is saved" for automatic
   printing.

**Direct printing** (Settings > Bill printing > Direct printing) sends the
bill in the printer's own ESC/POS language instead of through the Windows
page driver: it prints at once with no print window, cuts the paper after
each bill, and prints Tamil names (the bill is drawn as a picture with the
PC's or phone's Tamil font). On the PC it uses the Bill printer chosen above.
On an Android phone, pair the printer in the phone's Bluetooth settings,
then choose it under Direct printing.

With direct printing off, the bill keeps to the printer's printable width (72 mm on an 80 mm roll,
48 mm on a 58 mm roll) so amounts are not cut off. In this mode bills
print in English letters only.

## All phones print on the shop PC's printer

For a shop with one PC and a wired printer, and several phones (owner and
staff). The PC does not need the Smart Kadai app, only the small
**Smart Kadai Printer** helper (`print_helper/`).

1. On the PC: run `SmartKadaiPrinter-Setup.exe` (from the "Build the PC
   printer helper" GitHub Actions run) and press Next. If Windows says
   "Windows protected your PC", press More info > Run anyway. It installs,
   opens the firewall for the phones, starts when Windows starts, and opens
   its page showing the printer it uses (a TVS / thermal printer is picked
   by itself) with a **Print a test** button.
2. On each phone: Settings > Bill printing > turn on **Direct printing** >
   **Shop PC printer (Wi-Fi)** > **Find PC**. The phone must be on the same
   Wi-Fi as the PC. If it is not found, type the address shown on the PC's
   page.
3. Press **Print a test bill** on the phone.

The phone draws the bill itself (same Tamil bill as direct printing) and
sends it to the PC, which prints bills from all phones one by one in the
order they arrive. If the PC cannot be reached the phone says so, and the
bill can be printed again from past bills. The desktop icon "Smart Kadai
Printer" shows the last bills printed and lets you change the printer.

**If the PC cannot be reached** (switched off, Wi-Fi down), a phone that
also has its own USB or Bluetooth printer set up under Direct printing
prints the bill there instead and says so. Without one, the phone shows
the problem and the bill can be printed again from past bills.

**No Wi-Fi router?** The phones and the PC only need to be on the same
network; no internet is needed. A desktop PC usually has no Wi-Fi, so pick
one:
- A basic Wi-Fi router, with the PC plugged into it by a network cable
  (most reliable; nothing to switch on each day).
- A USB Wi-Fi adapter in the PC, then either the PC's own Mobile hotspot
  (Windows Settings > Network & internet > Mobile hotspot) or one phone's
  hotspot that the PC and the other phones join.
"Find PC" looks on whichever of these the phone is on, including the PC's
own hotspot (192.168.137.1).

## Voice through Chrome (free)

Speech-to-text uses Google Chrome's built-in speech recognition, which is
free and supports Tamil (ta-IN) with words streaming while you speak.

1. When Smart Kadai starts, it opens a small **Smart Kadai voice** window in
   Chrome. The first time, click **Allow** for the microphone.
2. Click the big button in that window, or press **F2** in Smart Kadai, and
   speak. Each item goes on the bill when you finish saying it.
3. Choose **English (en-IN)** in the window if the speaker uses only English.

Needs Google Chrome and internet. The page runs on `127.0.0.1:47811` on this
PC only. Every phrase heard is saved in the `voice_log` table with what it
became, so accuracy can be checked after a few days at the counter. The
speech service is behind `lib/voice/speech_service.dart`, so a paid service
(for example Sarvam AI) can replace Chrome later without changing billing.

To try the helper without the app: `dart run tool/voice_helper_preview.dart`.

## Run and test

```
flutter pub get
flutter test
flutter run -d windows
```

GitHub Actions builds the Windows app on every push to `main`; download it
from the run's **smart-kadai-windows** artifact.

## Code map

| Folder | What is in it |
| --- | --- |
| `lib/core` | Units and conversion |
| `lib/catalogue` | Product and variant model |
| `lib/data` | SQLite schema, repository, starter catalogue |
| `lib/voice` | Tamil transliteration, sound keys, number and unit words, utterance parser, product matcher, speech service interface |
| `lib/billing` | Bill and bill lines, stock change per line |
| `lib/auth` | Logins, PIN hashing, owner and staff permissions |
| `lib/customers` | Credit book and expenses |
| `lib/purchases` | Suppliers, purchase bills, payments, bill photo reader |
| `lib/reports` | Sales and purchase figures, CSV export |
| `lib/printing` | Bill PDF for thermal rolls and A5 |
| `lib/ui` | Desktop screens: login, shell, billing, products, stock, purchases, reports, settings |
