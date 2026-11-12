/// Decides whether a background device scan should skip the app inventory call.
///
/// Automatic discovery may see a paired device before its CoreDevice tunnel is
/// usable. Once the selected iPhone has a live tunnel, loading its app inventory
/// lets the existing guarded updater compare and install newer app builds.
bool shouldDeferAutomaticIosAppsInventory({
  required bool automatic,
  required bool selectedDeviceTunnelConnected,
  required bool selectedDeviceIsWired,
}) =>
    automatic &&
    !selectedDeviceTunnelConnected &&
    !selectedDeviceIsWired;
