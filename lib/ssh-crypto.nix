# SSH key exchange for every sshd in the fleet (running system and initrd).
# Post-quantum hybrids first (ML-KEM-768, sntrup761; OpenSSH ≥ 9.9 / 9.0);
# curve25519 stays as the fallback for clients without them. Classical
# Diffie-Hellman groups and the NIST curves are not offered.
# Signatures (host and user keys) are Ed25519 everywhere: OpenSSH ships no
# post-quantum signature keys yet.
{
  kexAlgorithms = [
    "mlkem768x25519-sha256"
    "sntrup761x25519-sha512"
    "sntrup761x25519-sha512@openssh.com"
    "curve25519-sha256"
    "curve25519-sha256@libssh.org"
  ];
}
