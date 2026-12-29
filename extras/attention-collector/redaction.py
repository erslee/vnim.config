"""Removes secret values from text before the attention monitor stores it."""
import re

# Secret values never reach the database, whatever the caller passes
SECRETS = re.compile(
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\Z)"
    r"|\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|\bgh[pousr]_\w{20,}|\bgithub_pat_\w{20,}|\bxox[a-z]-[\w-]{10,}|\bsk-[\w-]{16,}"
    r"|\beyJ[\w-]{8,}\.[\w-]{8,}(?:\.[\w-]*)?|\bBearer\s+[\w.~+/=-]{12,}",
    re.S,
)
SECRET_PAIRS = re.compile(
    r"(?i)([\"']?\b(?:\w*(?:password|passwd|secret|token|api[_-]?key|access[_-]?key)|sk|sig|signature|pwd|pin|otp)[\"']?"
    r"\s*[=:]\s*[\"']?)[^\s\"'&#|>,;]{4,}"
)


def redact(value):
    if not isinstance(value, str):
        return value
    return SECRET_PAIRS.sub(r"\1[redacted]", SECRETS.sub("[redacted]", value))
