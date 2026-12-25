import { createHash, generateKeyPair, randomBytes } from 'crypto';
import { promisify } from 'util';
import forge from 'node-forge';

/** Makes the certificate that identifies this TV. The iPad remembers its fingerprint when it pairs. */
export async function createCertificate(): Promise<{ key: string; cert: string }> {
  // Node makes the key, because doing it in plain JavaScript takes many seconds on a TV.
  const pair = await promisify(generateKeyPair)('rsa', {
    modulusLength: 2048,
    publicKeyEncoding: { type: 'spki', format: 'pem' },
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
  });
  const cert = forge.pki.createCertificate();
  cert.publicKey = forge.pki.publicKeyFromPem(pair.publicKey);
  cert.serialNumber = `00${randomBytes(15).toString('hex')}`;
  // Starts early, in case the TV's clock is wrong the first time.
  cert.validity.notBefore = new Date(Date.UTC(2020, 0, 1));
  cert.validity.notAfter = new Date(Date.UTC(2049, 11, 31));
  const name = [{ name: 'commonName', value: 'AirTV' }];
  cert.setSubject(name);
  cert.setIssuer(name);
  cert.setExtensions([
    { name: 'basicConstraints', cA: false },
    { name: 'extKeyUsage', serverAuth: true },
    { name: 'subjectAltName', altNames: [{ type: 2, value: 'airtv.local' }] },
  ]);
  cert.sign(forge.pki.privateKeyFromPem(pair.privateKey), forge.md.sha256.create());
  return { key: pair.privateKey, cert: forge.pki.certificateToPem(cert) };
}

export const sha256 = (text: string): string => createHash('sha256').update(text).digest('hex');
