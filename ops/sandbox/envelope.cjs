'use strict';
const c=require('node:crypto');
function encrypt(payload,pem){
 const pub=c.createPublicKey(pem);
 if(pub.asymmetricKeyType!=='rsa'||pub.asymmetricKeyDetails.modulusLength<3072)throw Error('RSA-3072 public key required');
 const key=c.randomBytes(32),iv=c.randomBytes(12),cipher=c.createCipheriv('aes-256-gcm',key,iv);
 const body=Buffer.concat([cipher.update(JSON.stringify(payload)),cipher.final()]);
 return {fingerprint:c.createHash('sha256').update(pem).digest('hex'),key:c.publicEncrypt({key:pub,oaepHash:'sha256',padding:c.constants.RSA_PKCS1_OAEP_PADDING},key).toString('base64'),iv:iv.toString('base64'),tag:cipher.getAuthTag().toString('base64'),body:body.toString('base64')};
}
module.exports={encrypt};
