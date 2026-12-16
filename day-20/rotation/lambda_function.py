"""Rotates the app's PostgreSQL credentials in Secrets Manager: alternating users.

The secret holds one of two users, `app` and `app_clone`. Each rotation sets a new password on the
user that is *not* current and then makes that one current. The previous user keeps its password
until the rotation after next, so an app that still has the old credentials keeps working while
the new ones reach it. (Changing the password of the user in use, single-user rotation, breaks
every client that hasn't picked up the new value yet.)

The password change is done by a separate role, `rotator`, whose credentials are in their own
secret (`masterarn` in the app's secret). The app's users can't change passwords.

Secrets Manager calls the function four times per rotation (Step): createSecret, setSecret,
testSecret, finishSecret. Each step must be safe to repeat: Secrets Manager retries on errors.
"""

import json
import logging

import boto3
import pg8000.native

log = logging.getLogger()
log.setLevel(logging.INFO)

CLONE_SUFFIX = "_clone"
GROUP_ROLE = "app_rw"  # the privileges; both users are members
# Characters that cause trouble in connection strings and shell quoting.
EXCLUDE = "/@\"'\\:;?&=+$,#%[]{}|<>`^ "

sm = boto3.client("secretsmanager")


def lambda_handler(event, _context):
    arn, token, step = event["SecretId"], event["ClientRequestToken"], event["Step"]

    meta = sm.describe_secret(SecretId=arn)
    if not meta.get("RotationEnabled"):
        raise ValueError(f"rotation is not enabled for {arn}")
    stages = meta["VersionIdsToStages"]
    if token not in stages:
        raise ValueError(f"version {token} has no stage on {arn}")
    if "AWSCURRENT" in stages[token]:
        log.info("%s: version %s is already AWSCURRENT", step, token)
        return
    if "AWSPENDING" not in stages[token]:
        raise ValueError(f"version {token} is not AWSPENDING on {arn}")

    {"createSecret": create_secret, "setSecret": set_secret,
     "testSecret": test_secret, "finishSecret": finish_secret}[step](arn, token)
    log.info("%s done for version %s", step, token)  # never log a secret value


def get_secret(arn, stage=None, token=None):
    args = {"SecretId": arn}
    if token:
        args["VersionId"] = token
    if stage:
        args["VersionStage"] = stage
    secret = json.loads(sm.get_secret_value(**args)["SecretString"])
    missing = {"engine", "host", "username", "password"} - secret.keys()
    if missing:
        raise KeyError(f"secret {arn} lacks {sorted(missing)}")
    return secret


def other_user(username):
    if username.endswith(CLONE_SUFFIX):
        return username[: -len(CLONE_SUFFIX)]
    return username + CLONE_SUFFIX


def create_secret(arn, token):
    """New version AWSPENDING: everything from AWSCURRENT, the other user, a new password."""
    current = get_secret(arn, "AWSCURRENT")
    try:
        get_secret(arn, "AWSPENDING", token)
        log.info("createSecret: AWSPENDING already exists")
        return
    except sm.exceptions.ResourceNotFoundException:
        pass
    pending = dict(current)  # host, port, dbname, masterarn stay
    pending["username"] = other_user(current["username"])
    pending["password"] = sm.get_random_password(
        PasswordLength=32, ExcludeCharacters=EXCLUDE)["RandomPassword"]
    sm.put_secret_value(SecretId=arn, ClientRequestToken=token,
                        SecretString=json.dumps(pending), VersionStages=["AWSPENDING"])


def set_secret(arn, token):
    """Sets the pending password in the database, as the rotator role."""
    pending = get_secret(arn, "AWSPENDING", token)
    if connect(pending, quiet=True):
        log.info("setSecret: the pending credentials already work")
        return
    current = get_secret(arn, "AWSCURRENT")
    master = get_secret(current["masterarn"], "AWSCURRENT")
    if master["host"] != pending["host"]:
        raise ValueError("the rotator's secret is for a different database")

    db = connect(master)
    try:
        user = pg8000.native.identifier(pending["username"])
        password = pg8000.native.literal(pending["password"])
        exists = db.run("SELECT 1 FROM pg_roles WHERE rolname = :u", u=pending["username"])
        if exists:
            db.run(f"ALTER ROLE {user} WITH LOGIN PASSWORD {password}")
        else:
            db.run(f"CREATE ROLE {user} WITH LOGIN PASSWORD {password} IN ROLE {GROUP_ROLE}")
    finally:
        db.close()


def test_secret(arn, token):
    db = connect(get_secret(arn, "AWSPENDING", token))
    if not db:
        raise RuntimeError("the pending credentials don't work")
    try:
        db.run("SELECT count(*) FROM visits")  # can it use the app's data, not just log in?
    finally:
        db.close()


def finish_secret(arn, token):
    stages = sm.describe_secret(SecretId=arn)["VersionIdsToStages"]
    current = next(v for v, s in stages.items() if "AWSCURRENT" in s)
    sm.update_secret_version_stage(SecretId=arn, VersionStage="AWSCURRENT",
                                   MoveToVersionId=token, RemoveFromVersionId=current)


def connect(secret, quiet=False):
    try:
        return pg8000.native.Connection(
            user=secret["username"], password=secret["password"], host=secret["host"],
            port=int(secret.get("port", 5432)), database=secret.get("dbname", "postgres"),
            timeout=5)
    except pg8000.native.DatabaseError as e:
        if quiet:
            return None
        # e.args[0] is the server's error with code and message; no credentials in it.
        raise RuntimeError(f"login as {secret['username']} failed: {e.args[0].get('M')}") from None
