"""Redact before printing or persisting build output. Never handle key material here."""
import re
import sys

for line in sys.stdin:
    if re.search(r'(?i)BEGIN .*PRIVATE KEY|<data>|([a-z0-9+/]{160,})|P12_PASSWORD|MAIN_PROFILE_BASE64|P12_BASE64|TG_API_HASH|APP_CONFIG_API_HASH', line):
        print('[redacted build line]')
    else:
        print(re.sub(r'(?i)(?<![0-9a-f])[0-9a-f]{32}(?![0-9a-f])', '[redacted]', line), end='')
