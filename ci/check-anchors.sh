#!/bin/sh
# Verify that the frontend/backend anchors used by pve-nas-mount still exist.
# Usage: ci/check-anchors.sh <path-to-pve-manager-checkout>
set -e
ROOT="${1:?usage: check-anchors.sh <pve-manager checkout>}"
fail=0

check() {
    if grep -q "$2" "$ROOT/$1"; then
        echo "ok    $1: $2"
    else
        echo "FAIL  $1: $2"
        fail=1
    fi
}

check www/manager6/node/Config.js      "Ext.define('PVE.node.Config'"
check www/manager6/lxc/Resources.js    "Ext.define('PVE.lxc.RessourceView'"
check www/manager6/panel/ConfigPanel.js "insertNodes: function"
check www/manager6/panel/ConfigPanel.js "activateCard: function"
check www/manager6/lxc/Resources.js    "text: gettext('Add')"
check www/index.html.tpl               "pvemanagerlib.js"
check www/index.html.tpl               "Ext.onReady(function() { Ext.create('PVE.StdWorkspace');});"
check www/manager6/dc/StorageView.js   "PVE.dc.StorageView"
check www/manager6/dc/StorageView.js   "PVE.Utils.storageSchema"
check www/manager6/storage/AddWizard.js "PVE.storage.AddWizard"
check www/manager6/qemu/HardwareView.js "PVE.qemu.HardwareView"
check www/manager6/qemu/VirtiofsEdit.js "dirid"

# backend anchors
check PVE/API2.pm "subclass => \"PVE::API2::Nodes\""
check PVE/API2.pm "use PVE::API2::Nodes;"

exit $fail
