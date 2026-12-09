# Key exchange for every sshd (system and initrd): post-quantum hybrids first, curve25519
# as fallback; no classical DH groups or NIST curves. Signatures are Ed25519.
{
  kexAlgorithms = [
    "mlkem768x25519-sha256"
    "sntrup761x25519-sha512"
    "sntrup761x25519-sha512@openssh.com"
    "curve25519-sha256"
    "curve25519-sha256@libssh.org"
  ];
}
