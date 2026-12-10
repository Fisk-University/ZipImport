#!/bin/bash
set -e

ENV=$1
TAG=$2
FAIL=0  # Track if any validation fails

MODULE_NAME="ZipImport"
DATE=$(date +"%Y%m%d_%H%M%S")
S3_BUCKET="rw.rosenwald-ci-cd-logs-backups"

# Updated folder structure for logs and backups
LOG_DIR="/backup/logs/modules"
BACKUP_DIR="/backup/Rosenwald/modules/${MODULE_NAME}_${TAG}"
DEST_PATH="/var/www/html/omeka-s/modules/$MODULE_NAME"
SRC_PATH="${3:-/tmp/deployed-module}"  # the unpacked release; the SSM command passes its own temp folder

mkdir -p "$LOG_DIR" "$BACKUP_DIR"
LOG_FILE="$LOG_DIR/module_deploy_${MODULE_NAME}_${TAG}.log"

echo "[INFO] Deploying module: $MODULE_NAME - $TAG" | tee "$LOG_FILE"

# Backup existing
if [ -d "$DEST_PATH" ]; then
  echo "[INFO] Backing up current module..." | tee -a "$LOG_FILE"
  cp -r "$DEST_PATH" "$BACKUP_DIR/${MODULE_NAME}_preupdate"
fi

# Deploy files
mkdir -p "$DEST_PATH"
rsync -av "$SRC_PATH/" "$DEST_PATH/" >> "$LOG_FILE"

# Tell Omeka about the new version, the same as clicking "Upgrade" in the admin, so the
# module stays switched on. Changes nothing when the version is the same or lower.
echo "[STEP] Updating Omeka's record of the module version..." | tee -a "$LOG_FILE"
sudo -u www-data php "$DEST_PATH/.github/workflows/omeka-upgrade.php" "$MODULE_NAME" > /tmp/rwcf-upgrade-$$.txt 2>&1 && UPGRADE_OK=1 || UPGRADE_OK=0
tee -a "$LOG_FILE" < /tmp/rwcf-upgrade-$$.txt
rm -f /tmp/rwcf-upgrade-$$.txt
if [ "$UPGRADE_OK" != "1" ]; then
  echo "[ERROR] Omeka upgrade step failed" | tee -a "$LOG_FILE"
  FAIL=1
fi

# Validations
echo "[STEP] Validating structure..." | tee -a "$LOG_FILE"

[ ! -f "$DEST_PATH/config/module.ini" ] && echo "[ERROR] module.ini missing" | tee -a "$LOG_FILE" && FAIL=1
[ ! -d "$DEST_PATH/view" ] && echo "[ERROR] view/ directory missing" | tee -a "$LOG_FILE" && FAIL=1
find "$DEST_PATH/view" -name "*.phtml" | grep . || { echo "[ERROR] No .phtml templates found" | tee -a "$LOG_FILE"; FAIL=1; }

[ -f "$DEST_PATH/composer.json" ] && [ ! -d "$DEST_PATH/vendor" ] && echo "[WARN] composer.json present but vendor/ missing" | tee -a "$LOG_FILE"

echo "[STEP] Scanning Apache logs..." | tee -a "$LOG_FILE"
if tail -n 200 /var/log/apache2/error.log | grep -i "fatal" >> "$LOG_FILE"; then
  echo "[ERROR] Fatal errors found in Apache logs" | tee -a "$LOG_FILE"
  FAIL=1
else
  echo "[INFO] No fatal errors in logs" | tee -a "$LOG_FILE"
fi

# Rollback
if [ "$FAIL" == "1" ]; then
  echo "[ROLLBACK] Validation failed. Rolling back..." | tee -a "$LOG_FILE"
  rm -rf "$DEST_PATH"
  cp -r "$BACKUP_DIR/${MODULE_NAME}_preupdate" "$DEST_PATH"
  aws s3 cp "$LOG_FILE" "s3://${S3_BUCKET}/${ENV}/logs/modules/${MODULE_NAME}_${TAG}_FAILED.log"
  aws s3 cp --recursive "$BACKUP_DIR/" "s3://${S3_BUCKET}/${ENV}/backups/modules/${MODULE_NAME}_${TAG}/"
  echo "[INFO] Check rollback logs in S3" | tee -a "$LOG_FILE"
  echo "ROLLBACK_INITIATED"
  exit 1
fi

# Upload logs
# The SSM command removes its own temp folder when it ends. Old-style runs used fixed paths:
if [ "$SRC_PATH" = "/tmp/deployed-module" ]; then rm -rf /tmp/module-artifact.zip /tmp/deployed-module; fi
aws s3 cp "$LOG_FILE" "s3://${S3_BUCKET}/${ENV}/logs/modules/${MODULE_NAME}_deploy_${TAG}.log"
aws s3 cp --recursive "$BACKUP_DIR/" "s3://${S3_BUCKET}/${ENV}/backups/modules/${MODULE_NAME}_${TAG}/"
echo "[COMPLETE] $MODULE_NAME module deployment successful: $TAG" | tee -a "$LOG_FILE"
echo "DEPLOYMENT_SUCCESS"
