#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)

cd "$REPO_ROOT"

for command_name in terraform aws jq psql; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        printf 'Required command not found: %s\n' "$command_name" >&2
        exit 1
    fi
done

json_field() {
    local json=$1
    local expression=$2
    local value

    if ! value=$(printf '%s' "$json" | jq -er "$expression" 2>/dev/null); then
        printf 'Terraform output or secret is missing a required field.\n' >&2
        return 1
    fi

    printf '%s' "$value"
}

get_secret() {
    local secret_arn=$1
    local secret_string

    if ! secret_string=$(aws secretsmanager get-secret-value \
        --secret-id "$secret_arn" \
        --query SecretString \
        --output text); then
        printf 'Failed to read a Secrets Manager secret.\n' >&2
        return 1
    fi

    if [[ -z "$secret_string" || "$secret_string" == "None" ]]; then
        printf 'Secrets Manager returned an empty secret.\n' >&2
        return 1
    fi

    printf '%s' "$secret_string"
}

if ! outputs_json=$(terraform output -json); then
    printf 'Failed to read Terraform outputs. Run terraform init and apply first.\n' >&2
    exit 1
fi

master_secret_arn=$(json_field "$outputs_json" '.master_secret_arn.value')
service_secret_arns=$(json_field "$outputs_json" '.service_secret_arns.value')
identity_secret_arn=$(json_field "$service_secret_arns" '.["identity-service"]')
video_secret_arn=$(json_field "$service_secret_arns" '.["video-api"]')
notification_secret_arn=$(json_field "$service_secret_arns" '.["notification-service"]')

master_secret=$(get_secret "$master_secret_arn")
identity_secret=$(get_secret "$identity_secret_arn")
video_secret=$(get_secret "$video_secret_arn")
notification_secret=$(get_secret "$notification_secret_arn")

export PGHOST
export PGPORT
export PGUSER
export PGDATABASE=postgres
export PGSSLMODE=require
export PGPASSWORD
export IDENTITY_DB_PASSWORD
export VIDEO_DB_PASSWORD
export NOTIFICATION_DB_PASSWORD

PGHOST=$(json_field "$master_secret" '.host')
PGPORT=$(json_field "$master_secret" '.port | tostring')
PGUSER=$(json_field "$master_secret" '.username')
PGPASSWORD=$(json_field "$master_secret" '.password')
IDENTITY_DB_PASSWORD=$(json_field "$identity_secret" '.password')
VIDEO_DB_PASSWORD=$(json_field "$video_secret" '.password')
NOTIFICATION_DB_PASSWORD=$(json_field "$notification_secret" '.password')

cleanup() {
    unset PGPASSWORD IDENTITY_DB_PASSWORD VIDEO_DB_PASSWORD NOTIFICATION_DB_PASSWORD
    unset master_secret identity_secret video_secret notification_secret outputs_json
}
trap cleanup EXIT

psql -X --no-password --set=ON_ERROR_STOP=1 --file "$SCRIPT_DIR/create-databases.sql"
