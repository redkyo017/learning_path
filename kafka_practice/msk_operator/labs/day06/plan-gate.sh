#!/usr/bin/env bash
# Fail (exit 2) if a terraform plan would delete or replace an aws_mskconnect_connector.
# Usage: terraform plan -out=tfplan && terraform show -json tfplan > plan.json && bash plan-gate.sh plan.json
# Prints resource addresses only, never configuration values. Needs jq. Works on bash 3.2.
set -eu
if [ "$#" -ne 1 ] || [ ! -r "$1" ]; then
  echo "usage: plan-gate.sh <file from 'terraform show -json PLANFILE'>" >&2
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "plan-gate.sh: jq is required" >&2; exit 1; }
bad=$(jq -r '.resource_changes[]? | select(.type == "aws_mskconnect_connector") | select(.change.actions | index("delete")) | .address' "$1")
if [ -n "$bad" ]; then
  echo "BLOCKED: the plan deletes or replaces these connectors (offsets and duplicates at stake):" >&2
  echo "$bad" >&2
  exit 2
fi
echo "plan-gate: no connector is deleted or replaced"
