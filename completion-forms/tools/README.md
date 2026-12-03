# כלים להכנת התבניות

משמשים את כל אתרי טפסי הוועדות שבתיקייה `completion-forms/` (`general/`, `omer/`, `sdot-dan/`).
כל הפקודות כאן רצות מתוך התיקייה `completion-forms`.
הקוד של האתרים עצמם משותף: `shared/forms-app.js` ו-`shared/forms-app.css`.
כל אתר הוא תיקייה עם `index.html` קצר (כותרת וערכי ברירת מחדל), `forms.js` ותיקיית `templates/`.

התבניות הן קבצי ה-Word המקוריים, שבהם כל מקום למילוי הוחלף בתגית בצורה
`{{שם-שדה|הטקסט המקורי}}`. האתר מחליף כל תגית בערך שהוקלד. אם השדה נשאר ריק, חוזר הטקסט המקורי
(`<השלם מידע>` או קו ריק).

- `tag.py` - מתייג טפסים רשמיים של מינהל התכנון (עם `<השלם מידע>`), לפי התווית שלפני כל שדה.
  `python3 tools/tag.py מקור.docx יעד.docx`
- `tag_local.py` - מתייג טפסים עם קווים ריקים (`____`), לפי רשימת שדות לכל טופס (`MAPS`).
  `cd tools && python3 tag_local.py מקור.docx יעד.docx שם-הטופס`
- `blanks.py` - מציג את הקווים הריקים בטופס עם מספר לכל אחד, כדי לכתוב את הרשימה ב-`MAPS`.
- `build_forms.py` - בונה את `forms.js` של אתר (רשימת הטפסים והשדות של כל אחד).
  `python3 tools/build_forms.py general`

## הורדה כ-PDF של טפסי ה-Word (כללי, עומר)
האתר מוריד את טפסי ה-Word כ-PDF (ואפשר לסמן "הורדה כקובצי Word"). לכל תבנית יש שתי גרסאות PDF מוכנות:
`templates-pdf/` (מקומות השדות ריקים) ו-`templates-pdf-empty/` (הטופס כמו ב-Word כשלא מילאו כלום, עם "<השלם מידע>").
מיקומי השדות שמורים ב-`forms.js` (`pdfFields`). שדה שמולא נכתב במקום ובגודל של "<השלם מידע>" (עברית ב-DejaVu Sans,
ספרות ואנגלית ב-Tahoma, כמו ב-Word); שדה ריק מועתק בדיוק מהגרסה הריקה.
- `build_word_pdfs.py` - בונה אותן מתבניות ה-Word: צובע כל שדה בצבע משלו, ממיר ל-PDF ב-LibreOffice, מוצא כל שדה לפי
  הצבע ומוחק את הטקסט "<השלם מידע>". מריצים אחרי `build_forms.py`: `python3 tools/build_word_pdfs.py general`
  צריך פונטים ברוחב זהה לפונטים של Word (פרטים בראש הקובץ), אחרת שבירות השורות ב-PDF יהיו שונות.

## PDF מ-Word של מיקרוסופט (הדרך המדויקת)
כשמוגדר מזהה אפליקציה ב-`shared/ms-config.js`, האתר לא כותב על גרסת ה-PDF המוכנה. במקום זה הוא ממלא את קובץ ה-Word,
מעלה אותו לתיקייה זמנית `RamiForms-temp` ב-OneDrive של המשתמש, מקבל ממיקרוסופט PDF (Word עצמו ממיר, כך שהשורות נשברות
בדיוק כמו ב-Word) ומוחק את הקובץ הזמני (הוא עובר לסל המחזור של OneDrive). הקוד: `shared/word-pdf.js`.
כל משתמש מתחבר פעם אחת עם חשבון מיקרוסופט (פרטי או של העבודה).

רישום האפליקציה (פעם אחת, חינם):
1. נכנסים ל-https://entra.microsoft.com, אחר כך App registrations ואז New registration.
2. Name: `RamiForms`. Supported account types: האפשרות שכוללת גם *personal Microsoft accounts*.
3. Redirect URI: בוחרים **Single-page application (SPA)** ומדביקים את כתובת האתר ואחריה
   `/completion-forms/shared/ms-redirect.html` (למשל `https://<שם>.github.io/RamiForms/completion-forms/shared/ms-redirect.html`).
4. Register. מעתיקים את **Application (client) ID** ומדביקים אותו ב-`shared/ms-config.js` בתוך `MS_CLIENT_ID = '...'`.
5. מריצים `python3 tools/stamp_versions.py`.

## טפסי PDF (שדות דן)
בשדות דן הטפסים הם חוברות PDF עם קווים ריקים (`____`). האתר כותב את הטקסט מעל כל קו, לפי המיקום שלו.
- `pdf_blanks.py` - מציג את הקווים הריקים בכל עמוד, עם התווית שלפני כל קו.
  `python3 tools/pdf_blanks.py חוברת.pdf 3`
- `build_pdf_forms.py` - מפצל את החוברות לטופס PDF נפרד לכל מסמך (`sdot-dan/templates/`), מוצא את מיקום הקווים
  ובונה את `sdot-dan/forms.js`. השיוך של כל קו לשדה כתוב ברשימה `SITES` שבקובץ.
  `python3 tools/build_pdf_forms.py sdot-dan סט-טפסים-לאישור-תחילת-עבודות.pdf חוברת-הנחיות-וטפסים.pdf`

קבצי `.doc` ישנים צריך להמיר קודם ל-`.docx` (למשל: `soffice --headless --convert-to docx קובץ.doc`).

## הוספת אתר לוועדה חדשה
1. מתייגים את הטפסים לתוך `<אתר>/templates/`.
2. מוסיפים את רשימת הטפסים ל-`SITES` ב-`build_forms.py` ומריצים אותו.
3. מעתיקים את `index.html` מאתר קיים ומשנים כותרת וערכי ברירת מחדל (`SITE`).
4. מוסיפים קישור בדף הבית `index.html` (שבתיקייה הזו).

## אחרי שינוי בקבצי האתר (`.js` / `.css`)
כדי שהדפדפנים לא יציגו גרסה ישנה מהזיכרון שלהם, מריצים מתיקיית הריפו (לא מתוך `completion-forms`):
`python3 tools/stamp_versions.py`
הסקריפט מוסיף לכל קובץ שהדפים טוענים מספר גרסה לפי התוכן שלו (`?v=...`), כך שכל שינוי מקבל כתובת חדשה.

