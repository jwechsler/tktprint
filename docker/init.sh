#!/bin/bash
# Creates this machine's config files when they don't exist, and never changes ones that do.
# start-printer.sh and bin/docker-startup run it; run it by hand before docker-compose.prod.yml.
set -e
cd "$(dirname "${BASH_SOURCE[0]}")/.."

AUTH_FILE=config/authorization.yml
PRINTER_FILE=config/printer.yml

if [ ! -f "$AUTH_FILE" ]; then
    password=$(openssl rand -hex 16)
    # Readable by the owner only: it holds the production password
    (umask 077 && cat > "$AUTH_FILE") << EOF
development:
  username: "dev_user"
  password: "dev_password"

test:
  username: "test_user"
  password: "test_password"

production:
  username: "tktprint"
  password: "$password"
EOF
    echo "Created $AUTH_FILE. The production login, shown only this once:"
    echo "    username: tktprint"
    echo "    password: $password"
    echo "Put it in stagemgr's ticket printer service URL."
elif grep -Eq '^[^#]*password:[[:space:]]*["'"'"']?(prod_password|your_password)\b' "$AUTH_FILE"; then
    echo "WARNING: $AUTH_FILE still has the published example password for production."
    echo "         Change it there and in stagemgr's ticket printer service URL."
fi

if [ ! -f "$PRINTER_FILE" ]; then
    cp config/printer.yml.example "$PRINTER_FILE"
    echo "Created $PRINTER_FILE from the example. Edit it to set this machine's printer"
    echo "and the contact lines on its tickets (development prints PDFs by default)."
elif ! grep -Eq '^[^#]*contact_lines:' "$PRINTER_FILE"; then
    echo "NOTE: $PRINTER_FILE has no contact_lines, so tickets print without the theater's"
    echo "      address, website and phone. See config/printer.yml.example."
fi
