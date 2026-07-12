import hashlib
import os
import base64
import sys
import configparser

def generate_qbittorrent_hash(password):
    salt = os.urandom(16)
    iterations = 100000
    algorithm = 'sha512'
    
    dk = hashlib.pbkdf2_hmac(algorithm, password.encode(), salt, iterations)
    encoded_salt = base64.b64encode(salt).decode()
    encoded_hash = base64.b64encode(dk).decode()
    
    return f'@ByteArray({encoded_salt}:{encoded_hash})'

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

conf_path = "/srv/media-server/qbittorrent/qBittorrent/config/qBittorrent.conf"

# Read config
config = configparser.ConfigParser(interpolation=None)
# Prevent configparser from converting keys to lowercase
config.optionxform = str

if os.path.exists(conf_path):
    config.read(conf_path)

if 'Preferences' not in config:
    config['Preferences'] = {}

# --- Credentials (loaded from .env — no hardcoded defaults) ---
password = os.environ.get("MEDIA_SERVER_PASSWORD")
qbt_user = os.environ.get("QBITTORRENT_USER")
save_path = os.environ.get("QBITTORRENT_SAVE_PATH", "/downloads")
upload_script = os.environ.get("UPLOAD_ON_COMPLETE_SCRIPT", "/scripts/upload-on-complete.sh")

if not password:
    print("ERROR: MEDIA_SERVER_PASSWORD is not set in .env. Aborting.", file=sys.stderr)
    sys.exit(1)

if not qbt_user:
    print("ERROR: QBITTORRENT_USER is not set in .env. Aborting.", file=sys.stderr)
    sys.exit(1)

# Set password hash
config['Preferences']['WebUI\\Password_PBKDF2'] = generate_qbittorrent_hash(password)

# Set username
config['Preferences']['WebUI\\Username'] = qbt_user

# Set correct save path (prevent phone internal storage fills)
config['Preferences']['Downloads\\SavePath'] = save_path
config['Preferences']['Downloads\\TempPath'] = save_path + "/incomplete/"
config['Preferences']['Downloads\\TempPathEnabled'] = 'true'

# Enable autorun hook for upload-on-complete
config['Preferences']['AutoRun\\enabled'] = 'true'
config['Preferences']['AutoRun\\Program'] = f'{upload_script} "%N" "%F" "%C"'

# Allow connection from anywhere by disabling host header validation and CSRF
config['Preferences']['WebUI\\CSRFProtection'] = 'false'
config['Preferences']['WebUI\\HostHeaderValidation'] = 'false'

with open(conf_path, 'w') as f:
    config.write(f, space_around_delimiters=False)

print(f"Successfully configured qBittorrent:")
print(f"  Username  : {qbt_user}")
print(f"  SavePath  : {save_path}")
print(f"  AutoRun   : {upload_script}")
print(f"  Password  : [hash written to config]")
