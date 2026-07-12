import urllib.request
import json
import re
import os

domains = [
    "1337x.to",
    "1337x.st",
    "1337x.ws",
    "eztv.re",
    "eztv.tf",
    "eztv.yt",
    "nyaa.si",
    "thepiratebay.org",
    "rutracker.org",
    "yts.mx",
    "yts.pm",
    "yts.lt"
]

hosts_path = "/etc/hosts"
temp_hosts = "/tmp/hosts.new"

resolved_entries = []

print("Resolving domains via Google DNS-over-HTTPS (DoH)...")
for domain in domains:
    try:
        url = f"https://dns.google/resolve?name={domain}&type=A"
        req = urllib.request.Request(url, headers={'Accept': 'application/json'})
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read().decode('utf-8'))
            if data.get("Status") == 0 and "Answer" in data:
                ips = [ans["data"] for ans in data["Answer"] if ans["type"] == 1]
                if ips:
                    print(f"[✓] {domain} -> {ips}")
                    for ip in ips:
                        # Validate IP address format
                        if re.match(r"^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$", ip):
                            resolved_entries.append(f"{ip:<15} {domain}")
            else:
                print(f"[✗] {domain} (could not resolve or status != 0)")
    except Exception as e:
        print(f"[!] Error resolving {domain}: {e}")

if not resolved_entries:
    print("No domains resolved successfully. Exiting without changing /etc/hosts.")
    exit(0)

# Read existing hosts
with open(hosts_path, 'r') as f:
    hosts_content = f.read()

# Strip any existing automated block
hosts_content = re.sub(
    r"# >>> AUTOMATED TORRENT HOSTS <<<\n.*?\n# <<< AUTOMATED TORRENT HOSTS <<<\n?",
    "",
    hosts_content,
    flags=re.DOTALL
)

# Append new automated block
new_block = "\n# >>> AUTOMATED TORRENT HOSTS <<<\n"
new_block += "\n".join(resolved_entries)
new_block += "\n# <<< AUTOMATED TORRENT HOSTS <<<\n"

updated_hosts = hosts_content.rstrip() + new_block

with open(temp_hosts, 'w') as f:
    f.write(updated_hosts)

# Overwrite /etc/hosts
os.system(f"cp {temp_hosts} {hosts_path}")
print("Successfully updated /etc/hosts with real IP addresses!")
