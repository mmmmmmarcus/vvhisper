import { Denied } from './security.js';

// Apple Root CA - G3 from the system trust store (SHA256 63343abf…653e9179).
const root = Buffer.from('MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA==', 'base64');
const products = new Set(['com.vvhisper.ios.pro.yearly', 'com.vvhisper.ios.pro.monthly']);
// The verifier initializes randomness. Workers permit that only inside a request.
async function makeVerifier(environment) {
  const { SignedDataVerifier } = await import('@apple/app-store-server-library/dist/jws_verification.js');
  return new SignedDataVerifier([root], false, environment, 'com.vvhisper.ios', 6838627853);
}

export async function appleIdentity(input, verifier = makeVerifier) {
  try {
    const env = input.sandbox === true ? 'Sandbox' : 'Production';
    const apple = await verifier(env);
    const app = await apple.verifyAndDecodeAppTransaction(input.app);
    if (!app.appTransactionId || typeof app.appTransactionId !== 'string') throw new Denied();
    let proUntil = 0;
    if (input.subscription) {
      const tx = await apple.verifyAndDecodeTransaction(input.subscription);
      if (tx.appTransactionId !== app.appTransactionId || !products.has(tx.productId) ||
          tx.revocationDate != null || tx.isUpgraded || !Number.isSafeInteger(tx.expiresDate)) throw new Denied();
      proUntil = Math.floor(tx.expiresDate / 1000);
    }
    return { account: env + ':' + app.appTransactionId, proUntil };
  } catch { throw new Denied(403); }
}
