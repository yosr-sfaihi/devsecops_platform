#!/usr/bin/env python3
"""Offline IAM evaluator for least-privilege unit tests.

Reads the policies ACTUALLY deployed on a role (inline + attached + permissions
boundary) through the IAM API (LocalStack or AWS) and evaluates a request with
AWS semantics:
  * wildcard matching on Action / Resource (``*`` and ``?``), NotAction/NotResource
  * explicit Deny wins over Allow
  * effective permission = identity policies  INTERSECT  permissions boundary
Statements carrying a Condition are evaluated as "allowed only if the condition
holds" -> reported as not granted unconditionally (conservative).

Why: LocalStack Community's iam:SimulatePrincipalPolicy only matches exact ARNs.
On real AWS use the official simulator (iam-least-privilege-test.sh --simulator).
"""

import fnmatch
import json
import subprocess
import sys
import urllib.parse
from functools import lru_cache


def aws(cli, *args):
    out = subprocess.run([*cli, *args, "--output", "json"], check=True, capture_output=True, text=True)
    return json.loads(out.stdout or "{}")


def _doc(raw):
    if isinstance(raw, str):
        raw = json.loads(urllib.parse.unquote(raw))
    stmts = raw.get("Statement", [])
    return stmts if isinstance(stmts, list) else [stmts]


@lru_cache(maxsize=None)
def role_policies(cli, role):
    cli = list(cli)
    stmts = []
    for name in aws(cli, "iam", "list-role-policies", "--role-name", role)["PolicyNames"]:
        stmts += _doc(aws(cli, "iam", "get-role-policy", "--role-name", role, "--policy-name", name)["PolicyDocument"])
    for att in aws(cli, "iam", "list-attached-role-policies", "--role-name", role)["AttachedPolicies"]:
        stmts += managed(tuple(cli), att["PolicyArn"])
    boundary_arn = aws(cli, "iam", "get-role", "--role-name", role)["Role"].get("PermissionsBoundary", {}).get(
        "PermissionsBoundaryArn"
    )
    boundary = managed(tuple(cli), boundary_arn) if boundary_arn else None
    return stmts, boundary


@lru_cache(maxsize=None)
def managed(cli, arn):
    cli = list(cli)
    ver = aws(cli, "iam", "get-policy", "--policy-arn", arn)["Policy"]["DefaultVersionId"]
    return _doc(aws(cli, "iam", "get-policy-version", "--policy-arn", arn, "--version-id", ver)["PolicyVersion"]["Document"])


def _as_list(v):
    return v if isinstance(v, list) else [v]


def _match(patterns, value, case_insensitive=False):
    for p in _as_list(patterns):
        if case_insensitive:
            if fnmatch.fnmatchcase(value.lower(), p.lower()):
                return True
        elif fnmatch.fnmatchcase(value, p):
            return True
    return False


def _applies(stmt, action, resource):
    if "Action" in stmt and not _match(stmt["Action"], action, True):
        return False
    if "NotAction" in stmt and _match(stmt["NotAction"], action, True):
        return False
    if "Resource" in stmt and not _match(stmt["Resource"], resource):
        return False
    if "NotResource" in stmt and _match(stmt["NotResource"], resource):
        return False
    return True


def decide(stmts, action, resource):
    allowed = False
    for s in stmts:
        if not _applies(s, action, resource):
            continue
        if s.get("Effect") == "Deny":
            return "explicitDeny"
        if s.get("Effect") == "Allow" and "Condition" not in s:
            allowed = True
    return "allowed" if allowed else "implicitDeny"


def evaluate(cli, role, action, resource):
    stmts, boundary = role_policies(tuple(cli), role)
    identity = decide(stmts, action, resource)
    if identity != "allowed" or boundary is None:
        return identity
    b = decide(boundary, action, resource)
    return "allowed" if b == "allowed" else f"{b} (boundary)"


if __name__ == "__main__":
    # usage: iam_policy_eval.py <role-name> <action> <resource> [aws cli cmd...]
    role, action, resource, *cli = sys.argv[1:]
    print(evaluate(cli or ["aws"], role, action, resource))
