// המרת קובץ Word ממולא ל-PDF על ידי Word עצמו (Microsoft 365 / OneDrive), כך שה-PDF נראה בדיוק כמו ב-Word.
// איך זה עובד: מעלים את קובץ ה-Word הממולא לתיקייה זמנית ב-OneDrive של המשתמש, מבקשים ממיקרוסופט את הקובץ
// כ-PDF, ומוחקים את הקובץ הזמני. המשתמש מתחבר פעם אחת עם חשבון מיקרוסופט (פרטי או של העבודה).
// ההגדרה (מזהה האפליקציה) נמצאת ב-ms-config.js. כל עוד היא ריקה, האתר ממשיך לעבוד בדרך הקודמת.

const WordPdf = (() => {
    const GRAPH = 'https://graph.microsoft.com/v1.0';
    const SCOPES = ['Files.ReadWrite'];
    const TEMP_FOLDER = 'RamiForms-temp';
    const enabled = typeof MS_CLIENT_ID === 'string' && MS_CLIENT_ID.trim() !== '' && typeof msal !== 'undefined';

    let app = null;
    let ready = null;
    let account = null;

    if (enabled) {
        app = new msal.PublicClientApplication({
            auth: {
                clientId: MS_CLIENT_ID.trim(),
                authority: 'https://login.microsoftonline.com/common',
                // דף ריק שנפתח בחלון ההתחברות וחוזר ממנו (צריך להירשם ב-Azure בדיוק בכתובת הזו)
                redirectUri: new URL('../shared/ms-redirect.html', location.href).href
            },
            cache: { cacheLocation: 'localStorage' }
        });
        ready = app.initialize().then(() => {
            account = app.getAllAccounts()[0] || null;
            updateStatus();
        });
    }

    function updateStatus() {
        const el = document.getElementById('msStatus');
        if (!el) return;
        if (!enabled) { el.hidden = true; return; }
        el.hidden = false;
        el.innerHTML = account
            ? `ה-PDF נוצר ב-Word של מיקרוסופט · מחובר/ת כ-${escapeHtml(account.username)} · <a href="#" id="msSignOut">התנתקות</a>`
            : 'ה-PDF נוצר ב-Word של מיקרוסופט. בהורדה הראשונה ייפתח חלון התחברות לחשבון מיקרוסופט.';
        const out = document.getElementById('msSignOut');
        if (out) out.onclick = e => { e.preventDefault(); signOut(); };
    }

    const escapeHtml = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

    // חייב להיקרא ישר מהלחיצה על הכפתור (לפני await אחר), אחרת הדפדפן חוסם את חלון ההתחברות
    async function getToken() {
        await ready;
        const request = { scopes: SCOPES };
        if (account) {
            try {
                return (await app.acquireTokenSilent({ ...request, account })).accessToken;
            } catch (e) {
                if (!(e instanceof msal.InteractionRequiredAuthError)) throw e;
            }
        }
        const result = await app.acquireTokenPopup({ ...request, prompt: 'select_account' });
        account = result.account;
        app.setActiveAccount(account);
        updateStatus();
        return result.accessToken;
    }

    async function signOut() {
        await ready;
        const current = account;
        account = null;
        updateStatus();
        // מוחקים את ההתחברות רק מהדפדפן הזה, בלי לנתק את המשתמש מכל שירותי מיקרוסופט
        if (current) await app.clearCache({ account: current });
    }

    const sleep = ms => new Promise(r => setTimeout(r, ms));

    async function graph(token, method, path, body, headers = {}) {
        const response = await fetch(GRAPH + path, {
            method,
            headers: { Authorization: `Bearer ${token}`, ...headers },
            body
        });
        if (!response.ok) throw new Error(`Microsoft ${method} ${path}: ${response.status} ${await response.text()}`);
        return response;
    }

    // הכתובת להורדת ה-PDF. מבקשים דרך $batch כי שם מיקרוסופט מחזירה את הכתובת (Location) כטקסט,
    // ובבקשה רגילה היא מפנה אליה ודפדפנים לא תמיד מרשים לעקוב אחרי ההפניה.
    async function pdfLocation(token, itemId) {
        for (let attempt = 0; attempt < 6; attempt++) {
            const response = await graph(token, 'POST', '/$batch',
                JSON.stringify({ requests: [{ id: '1', method: 'GET', url: `/me/drive/items/${itemId}/content?format=pdf` }] }),
                { 'Content-Type': 'application/json' });
            const result = (await response.json()).responses[0];
            const location = result.headers && (result.headers.Location || result.headers.location);
            if (location) return { location };
            if (result.status === 200 && typeof result.body === 'string') return { base64: result.body };
            // קובץ שהועלה הרגע לפעמים עוד לא מוכן להמרה - מחכים ומנסים שוב
            if (result.status >= 500 || [404, 406, 409, 423, 429].includes(result.status)) {
                await sleep(1000 * (attempt + 1));
                continue;
            }
            throw new Error(`Microsoft PDF conversion: ${result.status} ${JSON.stringify(result.body)}`);
        }
        throw new Error('Microsoft PDF conversion: timed out');
    }

    async function convert(token, docxBlob) {
        const tempName = `${Date.now()}-${Math.random().toString(36).slice(2)}.docx`;
        const upload = await graph(token, 'PUT', `/me/drive/root:/${TEMP_FOLDER}/${tempName}:/content`, docxBlob,
            { 'Content-Type': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' });
        const item = await upload.json();
        try {
            const pdf = await pdfLocation(token, item.id);
            if (pdf.base64) {
                const bytes = Uint8Array.from(atob(pdf.base64), c => c.charCodeAt(0));
                return new Blob([bytes], { type: 'application/pdf' });
            }
            // כתובת זמנית שלא צריכה התחברות
            const response = await fetch(pdf.location);
            if (!response.ok) throw new Error(`PDF download: ${response.status}`);
            return new Blob([await response.arrayBuffer()], { type: 'application/pdf' });
        } finally {
            graph(token, 'DELETE', `/me/drive/items/${item.id}`).catch(e => console.warn('temp file not deleted', e));
        }
    }

    document.addEventListener('DOMContentLoaded', updateStatus);
    if (document.readyState !== 'loading') updateStatus();

    return { enabled, getToken, convert };
})();
