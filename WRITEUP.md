# Security Writeup — Hold office-hours board

## The defect: session token exposed in a URL → account takeover

**Where:** `app.py`, the `load_user` request hook, together with the
device-handoff link in `templates/mine.html`.

The "My bookings" page offered a device-handoff link built like this:

```jinja
<a href="{{ url_for('mine', sid=sid) }}">open my bookings on this browser</a>
```

where `sid` was the user's real session token. And `load_user` accepted that
token straight from the query string:

```python
token = request.args.get("sid") or request.cookies.get("hold_session")
```

So the long-lived session token — the only thing that proves "I am Lea" — was
placed into a normal URL, and the server treated anyone presenting that URL as
fully logged in.

### Why that is a vulnerability

A session token is a password-equivalent secret. Putting it in a URL leaks it
through many everyday channels that are not supposed to hold secrets:

- **Browser history** on any shared or lab computer.
- **The `Referer` header** — when the user clicks any external link from that
  page, their browser sends the full `/me?sid=<token>` URL to the third-party
  site.
- **Server, proxy, and load-balancer access logs**, which routinely record full
  request URLs in plaintext.
- **Shared or bookmarked links** — the handoff link is *meant* to be copied
  around, so it naturally ends up pasted into chats, emails, and notes.

Anyone who obtains the URL becomes the user completely — no password needed —
and can read the private TA note, cancel the hold, or transfer it away. This is
broken authentication / session hijacking (OWASP A07:2021 — Identification and
Authentication Failures; see also CWE-598, "use of GET with sensitive data in
query string").

The cookie settings made it worse: the auth cookie was set with
`httponly=False` (readable by any JavaScript, so an XSS bug would also steal it)
and `samesite=None` (sent on cross-site requests).

### How to trigger it (reproduced against the running app)

Demo accounts: `lea@campus.edu` / `campus123` (holds a slot with a private note).

1. Sign in as Lea and open **My bookings** (`GET /me`).
2. Copy the device-handoff link at the bottom of the page. It looks like:
   `http://HOST/me?sid=0cc5d08a1d738ff7aa89378ff547106c72041de6508a595e`
   — the `sid` value is Lea's session token.
3. On a **different** browser (or an incognito window) that has **never logged
   in**, open that URL. You are now Lea.
4. Open her booking detail (`GET /bookings/1`). The private TA note is shown:

   > Makeup midterm window: bring ID to Evans 204. **Release code HOLD-2291.**
   > Do not forward this note.

No password was ever entered on the attacking browser.

Command-line proof of the same thing (no browser, no cookie — just the leaked
`sid`):

```bash
# Lea logs in; grab the token the handoff link would expose
SID=$(curl -s -c lea.txt -d 'email=lea@campus.edu&password=campus123' \
      http://localhost:3000/login -o /dev/null; \
      grep hold_session lea.txt | awk '{print $NF}')

# Attacker, no cookie at all, reads Lea's private note:
curl -s "http://localhost:3000/bookings/1?sid=$SID" | grep "Release code"
# -> <p>Makeup midterm window: ... Release code HOLD-2291. ...</p>
```

## The fix

Goal: keep the device-handoff feature, but never let the real session token
travel in a URL, and never authenticate from the query string.

**1. Authenticate only from the cookie** (`app.py`, `load_user`):

```python
# before: token = request.args.get("sid") or request.cookies.get("hold_session")
token = request.cookies.get("hold_session")
```

**2. Harden the auth cookie** (`app.py`, `persist_session_cookie`):

```python
response.set_cookie(
    "hold_session", g.session_token,
    httponly=True,              # JavaScript can't read the token
    samesite="Lax",             # not sent on cross-site requests
    secure=request.is_secure,   # HTTPS-only once deployed behind TLS
    path="/", max_age=60 * 60 * 24 * 14,
)
```

**3. Replace the token link with a one-time handoff code.** A new `handoffs`
table (`db.py`) stores short-lived, single-use codes:

```sql
CREATE TABLE IF NOT EXISTS handoffs (
    code TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id),
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    used_at TEXT
);
```

- `POST /handoff` mints a random code and shows the link `/handoff/<code>`.
- `GET /handoff/<code>` redeems it **once**, only within 5 minutes, then starts a
  *fresh* session for that user. The code is marked used, so a replay fails.

The code is not a session token: it is useless after one redemption or after it
expires, and compromising it costs an attacker at most one short window rather
than two weeks of full access.

### Proof the fix works (and does not break booking)

| Check | Result |
|-------|--------|
| Attacker replays `/bookings/1?sid=<token>` with no cookie | **HTTP 302 → login** (was: note disclosed) |
| Attacker replays `/me?sid=<token>` with no cookie | **HTTP 302 → login** |
| Auth cookie flags | `HttpOnly; SameSite=Lax` (Secure added under HTTPS) |
| Lea, signed in normally, opens her own booking | note still shown — flow intact |
| Student books an open slot | **HTTP 302**, booking created |
| New device redeems a fresh handoff link | signed in; **replaying the link fails** ("invalid or has expired") |

## Other issues noticed (not patched, flagged for completeness)

These are real but out of scope for the focused fix above; I list them so the
review is honest about what remains:

1. **No CSRF protection, and state-changing actions over GET.** `cancel` and
   `transfer` accept `GET`, so a crafted link or `<img>` can cancel a victim's
   hold or transfer it away (e.g. `.../bookings/<id>/transfer?email=attacker@x.edu`).
   Fix: require POST for all mutations and add CSRF tokens; `SameSite=Lax`
   (added above) already blunts the cross-site case.
2. **Any TA can open any booking**, not just the TA who owns the slot. The
   private note is template-gated to the student, so it is not exposed, but a
   TA can see every student's email. Fix: scope TA access to their own slots.
3. **Hard-coded dev `SECRET_KEY`** in `app.py`/`Dockerfile`. Set a real secret
   from the environment in production (the `.env.example` placeholder should be
   overridden, not shipped).
