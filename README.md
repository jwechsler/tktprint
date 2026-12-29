# TKTPrint

A small Rails API that turns JSON orders into physical theater tickets and receipts on a
[Boca](https://www.bocasystems.com/) thermal printer. It speaks FGL (Boca's Friendly Ghost
Language) over a raw TCP socket on port 9100, queues print jobs with Delayed Job, and keeps
its own SQLite database so it runs happily on a Raspberry Pi in the box office.

Built by [Theater Wit](https://www.theaterwit.org) in Chicago as a component of
[stagemgr](https://github.com/jwechsler/stagemgr), its ticketing system. Stagemgr posts each
sale here and the tickets come out of the printer at the counter.

## How it works

1. Stagemgr `POST`s an order (patron, performance, line items, payments, tickets).
2. An order whose status is `Unprinted` queues a print job. Delayed Job waits one second to
   batch any immediate updates, then prints.
3. `Printer` opens a socket to the Boca, sends the FGL for each ticket (barcode, logo, stub)
   and the receipt, and marks the order `Printed`.
4. Reprints go through `POST /orders/:id/print` or `PUT /orders/:id/reprint` and carry a
   REPRINT banner.

The theater logo named in `config/printer.yml` is uploaded to the printer's memory at boot by
`config/initializers/printer_logo_loader.rb`.
Receipts can carry up to three small icons ("flags") chosen by the caller; TKTPrint attaches
no meaning to them.

## Requirements

- Ruby 3.2.11, Rails 6.1 (see `Gemfile`)
- SQLite 3
- A Boca printer reachable on the network, or the virtual printer below

## Setup

```bash
bundle install
cp config/authorization.yml.example config/authorization.yml   # API credentials
cp config/printer.yml.example config/printer.yml               # this machine's printer
bundle exec rails db:setup
```

`config/printer.yml` is gitignored and keyed by `RAILS_ENV`. Each machine sets its own
printer address:

| address | effect |
|---|---|
| `192.168.x.x` | prints real tickets on that Boca |
| `"boca_printer"` | renders tickets to PDFs via the virtual printer (Docker) |
| `"localhost"` | skips printing entirely (what the specs use) |

Two processes are needed:

```bash
bundle exec rails server
bundle exec bin/delayed_job start
```

In production also export `SECRET_KEY_BASE`, `RAILS_ENV=production`, and optionally
`PORT`, `WEB_CONCURRENCY` and `RAILS_MAX_THREADS`.

Set `TKTPRINT_HOSTS` to the comma-separated hostnames and IPs the server answers to
(for example `tickets.example.org,192.168.1.20`). Rails rejects requests for any other
`Host`. Leave it unset to accept every host. Under Docker, put it in `.env`; the
compose files pass it to the web container and `start-printer.sh` keeps it across runs.

### HTTPS

The web server speaks plain HTTP, and every request carries the Basic Auth password, so
put HTTPS in front of it before stagemgr reaches it over any network you do not control.
With [Tailscale](https://tailscale.com) on this machine and on the stagemgr server, no
router configuration is needed:

1. In the Tailscale admin console, turn on MagicDNS and HTTPS certificates. Machine names
   appear in public certificate logs.
2. On this machine, have `tailscale serve` proxy HTTPS to port 3000 and keep doing so
   across reboots (`tailscale serve --help` gives the syntax for your version). The server
   is then `https://<machine>.<tailnet>.ts.net`.
3. Add that name to `TKTPRINT_HOSTS` in `.env`.
4. Set `TKTPRINT_BIND=127.0.0.1` in `.env`, so port 3000 is published only to this
   machine and the proxy is the only way in. Unset, the port answers on every interface.
5. Restart with `./start-printer.sh` (or `docker compose up -d`; a plain restart keeps the
   old environment).
6. From the stagemgr server, `curl -i https://<machine>.<tailnet>.ts.net/orders.json`
   should answer 401 with a valid certificate. Point stagemgr's `config/ticket_print.yml`
   at the `https://` URL.
7. If the password was ever sent over plain HTTP, change it in `config/authorization.yml`
   and in stagemgr's service URL, then close any router port forward to this machine.

### Contact lines on tickets

`contact_lines` in `config/printer.yml` holds up to three short lines (street address,
website, phone) printed small under the logo on every ticket. Without it, tickets carry none.

### Time zone

Logs and the tracking code on every ticket (patron code, date, time, order number) use the
machine's local time. Under Docker that is `TZ`, `America/Chicago` unless `.env` sets another
[zone name](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones). Outside Docker it
is the system's time zone. Show times on tickets print as stagemgr sent them, whatever `TZ` is.

### The `.env` file

`start-printer.sh` writes `.env` next to the code: `SECRET_KEY_BASE` (generated on first run),
`RAILS_ENV`, your user and group ids, and any of the settings in `.env.example` you have
added. The secret is there in plain text, so the script makes the file readable by its owner
only. Versions before 2027-01a left it world-readable; the next run fixes that. `.env` is
gitignored and never copied into a Docker image.

## Docker and the virtual printer

`./start-printer.sh` starts the web server and worker in Docker, creating
`config/printer.yml` and `config/authorization.yml` first when they are missing. It prints
the generated production password once. If stagemgr runs in Docker on the same machine (its
network is `site_default`), tktprint joins that network; otherwise it runs alone. When `config/printer.yml`
sends the current `RAILS_ENV` to `"boca_printer"`, it also starts a virtual Boca built from
[fgl-pdf](https://github.com/jwechsler/fgl-pdf). Every ticket and receipt is rendered to
`tmp/printed_tickets/NNNNNN.pdf`, with the raw FGL alongside and a line per ticket in
`index.jsonl`. This is the normal way to develop without a printer on the desk.

See `docker/README.md` for the compose layout, logs, console and production image, and
`.claude/skills/virtual-boca-printer/SKILL.md` for the rendering knobs (debug grid, feed DPI,
fonts).

## API

Every endpoint except `/up` requires HTTP Basic Auth with the credentials in
`config/authorization.yml` and uses the `.json` format.

**The server speaks plain HTTP** on port 3000 of every network interface (`0.0.0.0`) unless
`TKTPRINT_BIND` is set, and `force_ssl` is off, so the password and patron names cross the
network unencrypted. It is meant for a trusted box office LAN. Don't expose port 3000 to the
internet or a public Wi-Fi network; put HTTPS in front of it first (see [HTTPS](#https)).

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/up` | Health check: 200 when the app and its database work. No login |
| `GET` | `/orders` | List orders |
| `POST` | `/orders` | Create an order (prints if status is `Unprinted`) |
| `GET` | `/orders/:id` | Show an order |
| `PUT` | `/orders/:id` | Update an order (prints if status becomes `Unprinted`) |
| `GET` | `/orders/:id/find_by_remote` | Look up by the stagemgr `remote_id` |
| `POST` | `/orders/:id/print` | Force a reprint |
| `PUT` | `/orders/:id/reprint` | Reprint, replacing order data, tickets and flags if sent |
| `GET` | `/tickets?order_id=:id` | List an order's tickets |
| `PUT` | `/tickets/:id` | Update a ticket (for example its seat) |
| `POST` `GET` | `/print_batches` | Create or list print batches |
| `PUT` | `/print_batches/:batch_id/close` | Close a batch |

Example order:

```bash
curl -X POST http://localhost:3000/orders.json \
  -u dev_user:dev_password \
  -H "Content-Type: application/json" \
  -d '{
    "last_name": "Customer", "first_name": "Test",
    "performance_code": "TS001", "venue": "Theater Two", "theater": "Theater Wit",
    "title": "Test Show", "patron_code": "P1", "remote_id": 1001, "amount": "25.0",
    "performance_date": "2024-12-31", "performance_time": "2000-01-01T19:00:00.000+00:00",
    "flags": ["star", "heart"],
    "line_items_attributes": [{"description": "1 GENERAL", "amount": "25.0"}],
    "payments_attributes": [{"description": "MC ****4648::AUTH 123", "amount": "25.0"}],
    "tickets_attributes": [{"ticket_class": "GENERAL", "seat": ""}]
  }'
```

All text fields are sanitized (HTML tags stripped) before printing. `flags` is an optional
array of icon names from `config/flags.yml`.

## Tests

```bash
bundle exec rspec
```

Or in Docker, with no local Ruby: `./bin/docker-startup test [rspec arguments]`. It uses a
throwaway database.

Specs force the printer address to `localhost`, so nothing is ever sent to a printer.

Claude Code cloud sessions opened on this repository alone set themselves up with
`.claude/hooks/session-start.sh` (Ruby, gems, config from the examples, test database). In a
session with several repositories the hook doesn't run by itself; run it by hand, then use
`rbenv exec bundle exec rspec`. It does nothing on your own machine.

## Releases

Pull requests target the newest `release/YYYY-MM<letter>` branch, not `master`. See
[doc/releases.md](doc/releases.md).

## License

GPL-3.0. See `LICENSE`.
