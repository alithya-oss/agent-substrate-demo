// The pod credential bundle holds the private key, then the certificate chain, in one PEM file.
export function splitBundle(pem: string): { key: string; cert: string } {
  const end = pem.indexOf("-----END ");
  if (end < 0) throw new Error("credential bundle has no PEM block");
  const close = pem.indexOf("-----", end + "-----END ".length);
  if (close < 0) throw new Error("credential bundle has a truncated PEM block");
  const cut = close + 5;
  return { key: `${pem.slice(0, cut)}\n`, cert: pem.slice(cut).trimStart() };
}
