/// Whether a vault's on-chain owner is one of [ownAddresses], the addresses
/// the user expects to own it. A vault's Bitcoin deposit address is shown,
/// copied or sent to only when this holds: a deposit credits the on-chain
/// owner, and nothing else about a vault says who that is.
bool vaultOwnerIsOneOf(String? onChainOwner, Iterable<String?> ownAddresses) {
  if (onChainOwner == null || onChainOwner.isEmpty) return false;
  return ownAddresses.contains(onChainOwner);
}
