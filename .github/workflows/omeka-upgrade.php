<?php
// Run by deploy.sh right after the module's files are copied.
// Does what the "Upgrade" button in Omeka's admin does: when config/module.ini has a
// higher version than Omeka's database, it runs the module's upgrade code (if any) and
// records the new version, so the module stays switched on.
// When the version is the same or lower (a redeploy or a rollback), it changes nothing.
// Usage: php omeka-upgrade.php <ModuleName>

if (PHP_SAPI !== 'cli' || $argc !== 2) {
    fwrite(STDERR, "Usage: php omeka-upgrade.php <ModuleName>\n");
    exit(2);
}
$moduleId = $argv[1];

chdir('/var/www/html/omeka-s');
require 'bootstrap.php';
$app = Omeka\Mvc\Application::init(require 'application/config/application.config.php');
$services = $app->getServiceManager();
$manager = $services->get('Omeka\ModuleManager');

$module = $manager->getModule($moduleId);
if (!$module) {
    echo "[ERROR] Omeka has no module named $moduleId\n";
    exit(1);
}

$state = $module->getState();
$fileVersion = $module->getIni('version');
$dbVersion = $module->getDb('version');

if ($state === Omeka\Module\Manager::STATE_NEEDS_UPGRADE) {
    // There is no signed-in user on the command line, so allow this one action for this run only.
    $services->get('Omeka\Acl')->allow(null, 'Omeka\Module\Manager', 'upgrade');
    $manager->upgrade($module);
    echo "[INFO] Omeka now records $moduleId $fileVersion (was $dbVersion)\n";
    exit(0);
}

if (in_array($state, [Omeka\Module\Manager::STATE_ACTIVE, Omeka\Module\Manager::STATE_NOT_ACTIVE], true)) {
    echo "[INFO] No upgrade needed: $moduleId files are $fileVersion, Omeka records $dbVersion ($state)\n";
    exit(0);
}

echo "[ERROR] $moduleId is in state \"$state\" (files $fileVersion, Omeka records $dbVersion)\n";
exit(1);
