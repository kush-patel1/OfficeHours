# Hold — Architecture Sketch

A campus office-hours board. TAs post 20-minute slots; students hold one, read a
private note the TA left, cancel, or pass the slot to a classmate.

## Stack

- **Flask** (Python) — routing, request/response, sessions
- **Jinja** — server-rendered HTML templates
- **SQLite** — single-file database at `data/officehours.db`, created and seeded
  on the first request
- **Gunicorn** — production WSGI server (used in Docker)

```
Browser ──HTTP──> Flask (app.py) ──SQL──> SQLite (data/officehours.db)
                      │
                      └── Jinja templates (templates/*.html) ──> HTML
```

## Files

| File | Responsibility |
|------|----------------|
| `app.py` | Routes, session handling, the booking flow |
| `db.py` | Connection helper + schema (`init_db`) |
| `seed.py` | First-run demo users, slots, and bookings |
| `templates/` | Jinja pages (board, login, my bookings, booking detail, …) |
| `static/css/style.css` | Styling |

## Data model (`db.py`)

- **users** — `id, email (unique), password_hash, display_name, role ('student'|'ta')`
- **slots** — `id, ta_id → users, starts_at, location, topic`
- **bookings** — `id, slot_id → slots (UNIQUE, so one hold per slot), student_id → users, private_note`
- **sessions** — `token (primary key), user_id → users, created_at`
- **handoffs** *(added by the patch)* — `code, user_id, created_at, used_at` — one-time device-link codes

## How a login becomes a cookie the browser sends back

1. `POST /login` checks the email + password against `users.password_hash`
   (`werkzeug.security.check_password_hash` — passwords are hashed, never stored
   in plaintext).
2. On success, `create_session()` inserts a random 48-hex-char token
   (`secrets.token_hex(24)`) into the **sessions** table and stores it on
   `g.session_token`.
3. The `after_request` hook (`persist_session_cookie`) writes that token to the
   browser as the **`hold_session`** cookie.
4. On every later request, `before_request` (`load_user`) reads the
   `hold_session` cookie, looks the token up in **sessions**, joins to
   **users**, and sets `g.user`. That is how the server knows who you are.
5. `POST /logout` deletes the token row and clears the cookie.

(There is a second, separate cookie named `hold_flash` — that is Flask's own
signed cookie used only to carry one-off flash messages. It is not the auth
cookie.)

## Public board vs. booking detail

- **Public board (`GET /`)** — everyone, signed in or not, sees every upcoming
  slot: when, which TA, topic, location, and whether it is already held. It does
  **not** include any private note or any student's identity.
- **Booking detail (`GET /bookings/<id>`)** — a single booking. It shows the
  student's email and, **only to the student who holds it**, the TA's private
  note. A student may open only their own booking (others get 403); a TA may
  open bookings to see who signed up.

## Which actions change server state

| Action | Route | Method | Effect |
|--------|-------|--------|--------|
| Book | `/slots/<id>/book` | POST | inserts a **bookings** row (student only; blocked if already held) |
| Cancel | `/bookings/<id>/cancel` | GET/POST | deletes the **bookings** row (owner or any TA) |
| Transfer | `/bookings/<id>/transfer` | GET/POST | repoints `bookings.student_id` to another student by email (owner only) |
| Post slot | `/slots` | POST | inserts a **slots** row (TA only) |
| Login / register | `/login`, `/register` | POST | inserts a **sessions** row (and a **users** row on register) |
| Logout | `/logout` | POST | deletes the **sessions** row |
| Device link | `/handoff`, `/handoff/<code>` | POST / GET | mints / redeems a one-time handoff code *(patched)* |

Read-only routes (`/`, `/me`, `/bookings/<id>`, `/health`) change nothing.

## What the device-handoff link on "My bookings" does

It lets you continue the same signed-in session in another browser or on your
phone without typing your password again.

- **Before the patch** it did this the unsafe way: the link was
  `/me?sid=<your session token>` — your actual long-lived session token, placed
  directly in a URL. Opening that URL anywhere logged that browser in as you.
- **After the patch** the "My bookings" button mints a **single-use, 5-minute
  code** (`POST /handoff`). You paste the resulting `/handoff/<code>` link into
  the other browser; redeeming it (`GET /handoff/<code>`) starts a *brand-new*
  session there and immediately burns the code. Your real session token never
  travels in a URL.

See `WRITEUP.md` for why the old design was a security defect and how the fix
closes it.
