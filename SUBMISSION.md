# Submission guide

The assignment asks for four things. Here is where each lives and how to produce it.

| Deliverable | Where |
|-------------|-------|
| Hosted URL | you deploy it — see below |
| Architecture sketch | `ARCHITECTURE.md` |
| Security writeup (defect, trigger, patch) | `WRITEUP.md` |
| Patched repo | this folder (git history: baseline → fix → docs) |

## Run it locally first (sanity check)

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python app.py
```

Open http://localhost:3000. Log in as `lea@campus.edu` / `campus123`.

## Host it (free, Docker-based — Render)

The repo already has a `Dockerfile`, so any container host works. Render is the
simplest free option:

1. Push this folder to a new **GitHub repo** (see commands below).
2. Go to <https://render.com>, sign in, **New → Web Service**, connect the repo.
3. Render detects the `Dockerfile`. Set:
   - **Instance type:** Free
   - **Environment variable:** `SECRET_KEY` = a long random string of your own
     (do **not** keep the dev default). Generate one with:
     `python3 -c "import secrets; print(secrets.token_hex(32))"`
4. Create the service. Render builds and gives you a public URL like
   `https://hold-xxxx.onrender.com` — that is the URL you submit.

Notes:
- The app listens on port 3000; the Dockerfile and Render handle this.
- Free SQLite storage is **ephemeral** — the demo data re-seeds on restart,
  which is fine for a class demo. For durable data you'd attach a disk, but
  that is not required here.
- Alternatives that also take a Dockerfile: Fly.io, Railway, Koyeb.

## Push to GitHub

```bash
git branch -M main
git remote add origin https://github.com/<your-username>/<repo-name>.git
git push -u origin main
```

The history is already committed with three commits:
`Baseline → security fix → docs`. The security fix is one reviewable diff:

```bash
git show c7ada42   # the security patch
```

## Be ready to explain (the "walk the app" questions)

All four are answered in `ARCHITECTURE.md`, but in one breath each:

- **How a login becomes a cookie the browser sends back** — `POST /login`
  verifies the hashed password, `create_session()` stores a random token in the
  `sessions` table, and it's written to the browser as the `hold_session`
  cookie; every later request looks that cookie's token up to identify you.
- **Public board vs. booking detail** — the board (`/`) shows every slot to
  everyone with no private data; a booking detail (`/bookings/<id>`) shows one
  booking, and the private TA note only to the student who holds it.
- **Which actions change server state** — book, cancel, transfer, post-slot,
  login/register, logout (and the new handoff). Everything else is read-only.
- **What the device-handoff link does** — lets you continue your session on
  another device without re-entering your password. It *used* to do that by
  putting your real session token in the URL (the bug); it now mints a
  single-use, 5-minute code instead.
