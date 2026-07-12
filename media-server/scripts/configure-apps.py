import urllib.request
import urllib.parse
import json
import xml.etree.ElementTree as ET
import os
import sys

# Load .env file manually if running standalone
def load_env(env_path="/srv/media-server/.env"):
    if os.path.exists(env_path):
        with open(env_path, "r") as f:
            for line in f:
                if line.strip() and not line.strip().startswith("#"):
                    parts = line.strip().split("=", 1)
                    if len(parts) == 2:
                        key, val = parts[0].strip(), parts[1].strip()
                        if (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
                            val = val[1:-1]
                        os.environ[key] = val

load_env()

MEDIA_SERVER_USER = os.getenv("MEDIA_SERVER_USER", "")
MEDIA_SERVER_PASSWORD = os.getenv("MEDIA_SERVER_PASSWORD", "")
QBITTORRENT_USER = os.getenv("QBITTORRENT_USER", "")
RADARR_PORT = int(os.getenv("RADARR_PORT", "7878"))
SONARR_PORT = int(os.getenv("SONARR_PORT", "8989"))
PROWLARR_PORT = int(os.getenv("PROWLARR_PORT", "9696"))
QBITTORRENT_PORT = int(os.getenv("QBITTORRENT_PORT", "8080"))
FLARESOLVERR_PORT = int(os.getenv("FLARESOLVERR_PORT", "8191"))

# Abort early if critical credentials are not set
if not MEDIA_SERVER_PASSWORD:
    print("ERROR: MEDIA_SERVER_PASSWORD is not set in .env. Aborting.", file=sys.stderr)
    sys.exit(1)
if not QBITTORRENT_USER:
    print("ERROR: QBITTORRENT_USER is not set in .env. Aborting.", file=sys.stderr)
    sys.exit(1)

# 1. Parse API Keys from config.xml files
def get_api_key(config_path):
    try:
        tree = ET.parse(config_path)
        root = tree.getroot()
        apikey = root.find('ApiKey').text
        return apikey
    except Exception as e:
        print(f"Error parsing {config_path}: {e}")
        return None

radarr_key = get_api_key("/srv/media-server/radarr/config.xml")
sonarr_key = get_api_key("/srv/media-server/sonarr/config.xml")
prowlarr_key = get_api_key("/srv/media-server/prowlarr/config.xml")

print("Radarr key:", radarr_key)
print("Sonarr key:", sonarr_key)
print("Prowlarr key:", prowlarr_key)

# 2. Change qBittorrent password to environment password
def change_qbittorrent_password():
    url = f"http://localhost:{QBITTORRENT_PORT}/api/v2/auth/login"
    
    # Only try with the configured password from .env
    passwords_to_try = [MEDIA_SERVER_PASSWORD]
    logged_in = False
    sid = None
    active_pwd = None
    
    for pwd in passwords_to_try:
        try:
            data = urllib.parse.urlencode({'username': QBITTORRENT_USER, 'password': pwd}).encode('utf-8')
            req = urllib.request.Request(url, data=data)
            with urllib.request.urlopen(req) as resp:
                headers = resp.info()
                cookies = headers.get_all('Set-Cookie') or []
                sid = next((c.split(';')[0] for c in cookies if 'QBT_SID_' in c or 'SID=' in c), None)
                if sid:
                    print(f"Successfully logged into qBittorrent.")
                    logged_in = True
                    active_pwd = pwd
                    break
        except Exception as e:
            print(f"Failed qBittorrent login with password {pwd}: {e}")
            if hasattr(e, 'read'):
                try:
                    print("Error body:", e.read().decode('utf-8'))
                except:
                    pass
            
    if not logged_in or not sid:
        print("Could not log into qBittorrent.")
        return False
        
    if active_pwd == MEDIA_SERVER_PASSWORD:
        print(f"qBittorrent password is already set to {MEDIA_SERVER_PASSWORD}. Skipping change.")
        return True
        
    # Change password
    try:
        url_change = f"http://localhost:{QBITTORRENT_PORT}/api/v2/auth/changePassword"
        data_change = urllib.parse.urlencode({'oldPassword': active_pwd, 'newPassword': MEDIA_SERVER_PASSWORD}).encode('utf-8')
        req = urllib.request.Request(url_change, data=data_change)
        req.add_header('Cookie', sid)
        with urllib.request.urlopen(req) as resp:
            print(f"qBittorrent password successfully changed to {MEDIA_SERVER_PASSWORD}")
            return True
    except Exception as e:
        print(f"Error changing qBittorrent password: {e}")
        if hasattr(e, 'read'):
            try:
                print("Error body:", e.read().decode('utf-8'))
            except:
                pass
        return False

# 3. Add qBittorrent to Radarr/Sonarr
def add_download_client(port, apikey, app_name, category):
    # Check if already exists
    try:
        url = f"http://localhost:{port}/api/v3/downloadclient"
        req = urllib.request.Request(url)
        req.add_header('X-Api-Key', apikey)
        with urllib.request.urlopen(req) as resp:
            clients = json.loads(resp.read().decode('utf-8'))
            for client in clients:
                if client.get('name') == 'qBittorrent':
                    print(f"qBittorrent already added in {app_name}")
                    return True
    except Exception as e:
        print(f"Error checking download clients in {app_name}: {e}")
        
    # Add client
    try:
        payload = {
            "name": "qBittorrent",
            "enable": True,
            "protocol": "torrent",
            "priority": 1,
            "indexerPriority": 1,
            "removeCompletedDownloads": True,
            "removeFailedDownloads": True,
            "implementationName": "QBittorrent",
            "implementation": "QBittorrent",
            "configContract": "QBittorrentSettings",
            "fields": [
                {"name": "host", "value": "127.0.0.1"},
                {"name": "port", "value": QBITTORRENT_PORT},
                {"name": "username", "value": QBITTORRENT_USER},
                {"name": "password", "value": MEDIA_SERVER_PASSWORD},
                {"name": "category", "value": category},
                {"name": "useSsl", "value": False}
            ]
        }
        data = json.dumps(payload).encode('utf-8')
        url = f"http://localhost:{port}/api/v3/downloadclient"
        req = urllib.request.Request(url, data=data, method='POST')
        req.add_header('X-Api-Key', apikey)
        req.add_header('Content-Type', 'application/json')
        with urllib.request.urlopen(req) as resp:
            print(f"Successfully added qBittorrent to {app_name}")
            return True
    except Exception as e:
        print(f"Error adding qBittorrent to {app_name}: {e}")
        if hasattr(e, 'read'):
            try:
                print("Error body:", e.read().decode('utf-8'))
            except:
                pass
        return False

# 4. Add Radarr/Sonarr to Prowlarr
def add_app_to_prowlarr(app_name, implementation, config_contract, port, target_apikey):
    # Check if already exists
    try:
        url = f"http://localhost:{PROWLARR_PORT}/api/v1/applications"
        req = urllib.request.Request(url)
        req.add_header('X-Api-Key', prowlarr_key)
        with urllib.request.urlopen(req) as resp:
            apps = json.loads(resp.read().decode('utf-8'))
            for app in apps:
                if app.get('name') == app_name:
                    print(f"{app_name} already added to Prowlarr")
                    return True
    except Exception as e:
        print(f"Error checking Prowlarr applications: {e}")
        
    # Add application
    try:
        payload = {
            "name": app_name,
            "enable": True,
            "syncLevel": "fullSync",
            "implementation": implementation,
            "configContract": config_contract,
            "fields": [
                {"name": "prowlarrUrl", "value": f"http://localhost:{PROWLARR_PORT}"},
                {"name": "baseUrl", "value": f"http://localhost:{port}"},
                {"name": "apiKey", "value": target_apikey}
            ]
        }
        data = json.dumps(payload).encode('utf-8')
        url = f"http://localhost:{PROWLARR_PORT}/api/v1/applications"
        req = urllib.request.Request(url, data=data, method='POST')
        req.add_header('X-Api-Key', prowlarr_key)
        req.add_header('Content-Type', 'application/json')
        with urllib.request.urlopen(req) as resp:
            print(f"Successfully added {app_name} to Prowlarr")
            return True
    except Exception as e:
        print(f"Error adding {app_name} to Prowlarr: {e}")
        return False

# 5. Add FlareSolverr Proxy to Prowlarr
def add_flaresolverr_to_prowlarr():
    # Check if already exists
    try:
        url = f"http://localhost:{PROWLARR_PORT}/api/v1/indexerproxy"
        req = urllib.request.Request(url)
        req.add_header('X-Api-Key', prowlarr_key)
        with urllib.request.urlopen(req) as resp:
            proxies = json.loads(resp.read().decode('utf-8'))
            for proxy in proxies:
                if proxy.get('name') == 'FlareSolverr':
                    print("FlareSolverr proxy already added to Prowlarr")
                    return True
    except Exception as e:
        print(f"Error checking Prowlarr indexer proxies: {e}")
        
    # Add FlareSolverr indexer proxy
    try:
        payload = {
            "name": "FlareSolverr",
            "enable": True,
            "implementation": "FlareSolverr",
            "configContract": "FlareSolverrSettings",
            "fields": [
                {"name": "host", "value": f"http://localhost:{FLARESOLVERR_PORT}/"},
                {"name": "requestTimeout", "value": 60}
            ],
            "tags": []
        }
        data = json.dumps(payload).encode('utf-8')
        url = f"http://localhost:{PROWLARR_PORT}/api/v1/indexerproxy"
        req = urllib.request.Request(url, data=data, method='POST')
        req.add_header('X-Api-Key', prowlarr_key)
        req.add_header('Content-Type', 'application/json')
        with urllib.request.urlopen(req) as resp:
            print("Successfully added FlareSolverr indexer proxy to Prowlarr")
            return True
    except Exception as e:
        print(f"Error adding FlareSolverr proxy to Prowlarr: {e}")
        if hasattr(e, 'read'):
            try:
                print("Error body:", e.read().decode('utf-8'))
            except:
                pass
        return False

# Run changes
change_qbittorrent_password()
if radarr_key:
    add_download_client(RADARR_PORT, radarr_key, "Radarr", "radarr")
    add_app_to_prowlarr("Radarr", "Radarr", "RadarrSettings", RADARR_PORT, radarr_key)
if sonarr_key:
    add_download_client(SONARR_PORT, sonarr_key, "Sonarr", "sonarr")
    add_app_to_prowlarr("Sonarr", "Sonarr", "SonarrSettings", SONARR_PORT, sonarr_key)
if prowlarr_key:
    add_flaresolverr_to_prowlarr()

