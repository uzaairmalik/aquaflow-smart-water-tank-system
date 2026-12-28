from flask_login import UserMixin
import json
import os
from werkzeug.security import generate_password_hash, check_password_hash

# Users file location. Default is users.json next to this file, but on
# Azure App Service the app folder is reset on restart/redeploy, which
# deletes accounts created at runtime. Set AQUAFLOW_USERS_FILE to a
# persistent path (e.g. /home/aquaflow-users.json on Azure) so accounts
# survive restarts and redeploys.
USERS_FILE = os.environ.get('AQUAFLOW_USERS_FILE') or os.path.join(os.path.dirname(__file__), 'users.json')

SETTINGS_FILE = os.path.join(os.path.dirname(__file__), 'settings.json')


def load_users():
    # No account is ever auto-created here. The former built-in demo
    # account (previously behind an opt-in env flag) was removed
    # entirely in the 2026-12-19 security batch: a hardcoded credential
    # in source is a liability even when gated. Accounts exist only if
    # they are present in the users file (created during a controlled
    # registration window or provisioned by the operator).
    if not os.path.exists(USERS_FILE):
        return []

    try:
        with open(USERS_FILE, 'r', encoding='utf-8') as f:
            users = json.load(f)
            if not isinstance(users, list):
                users = []
    except Exception:
        users = []

    return users

def save_users(users):
    parent = os.path.dirname(USERS_FILE)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(USERS_FILE, 'w', encoding='utf-8') as f:
        json.dump(users, f, indent=2)

class User(UserMixin):
    """Simple User model backed by a JSON file.
    In a real deployment replace with a proper DB.
    """
    def __init__(self, id, username, email, password_hash):
        self.id = str(id)
        self.username = username
        self.email = email
        self.password_hash = password_hash

    @staticmethod
    def get(user_id):
        users = load_users()
        for u in users:
            if str(u['id']) == str(user_id):
                return User(u['id'], u['username'], u['email'], u['password_hash'])
        return None

    @staticmethod
    def get_by_username(username):
        users = load_users()
        for u in users:
            if u['username'] == username:
                return User(u['id'], u['username'], u['email'], u['password_hash'])
        return None

    @staticmethod
    def get_by_email(email):
        normalized = email.strip().lower()
        users = load_users()
        for u in users:
            if u['email'].strip().lower() == normalized:
                return User(u['id'], u['username'], u['email'], u['password_hash'])
        return None

    @staticmethod
    def email_exists(email):
        return User.get_by_email(email) is not None

    @staticmethod
    def create(username, email, password):
        users = load_users()
        if User.email_exists(email):
            raise ValueError('An account already exists for this email')
        # simple auto-increment id
        new_id = max([int(u['id']) for u in users]) + 1 if users else 1
        password_hash = generate_password_hash(password)
        user_dict = {
            'id': new_id,
            'username': username,
            'email': email,
            'password_hash': password_hash
        }
        users.append(user_dict)
        save_users(users)
        return User(new_id, username, email, password_hash)

    def check_password(self, password):
        return check_password_hash(self.password_hash, password)

    def to_dict(self):
        return {
            'id': self.id,
            'username': self.username,
            'email': self.email,
            'password_hash': self.password_hash,
        }

class Settings:
    DEFAULT_SETTINGS = {
        "defaultTheme": "light",
        "refreshInterval": "30000",
        "compactCards": True,
        "lowLevelThreshold": 20,
        "tdsThreshold": 450,
        "turbidityThreshold": 5,
        "autoMode": True,
        "anomalyLock": True,
        "manualTimeout": 30,
        "fcmPush": True,
        "audioChime": True
    }

    @staticmethod
    def get_all():
        if not os.path.exists(SETTINGS_FILE):
            return dict(Settings.DEFAULT_SETTINGS)
        try:
            with open(SETTINGS_FILE, 'r', encoding='utf-8') as f:
                return json.load(f)
        except:
            return dict(Settings.DEFAULT_SETTINGS)

    @staticmethod
    def save(settings_data):
        with open(SETTINGS_FILE, 'w', encoding='utf-8') as f:
            json.dump(settings_data, f, indent=2)
