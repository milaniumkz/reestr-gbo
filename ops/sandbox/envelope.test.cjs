const{test}=require('node:test'),assert=require('node:assert/strict'),c=require('node:crypto'),{encrypt}=require('./envelope.cjs');
test('initial test access is delivered only in an authenticated RSA/AES envelope',()=>{
 const {publicKey,privateKey}=c.generateKeyPairSync('rsa',{modulusLength:3072,publicKeyEncoding:{type:'spki',format:'pem'},privateKeyEncoding:{type:'pkcs8',format:'pem'}});
 const data={password:'a-private-password',accounts:Array(6).fill({phone:'+77000000011'})},e=encrypt(data,publicKey);
 assert(!JSON.stringify(e).includes(data.password));
 const key=c.privateDecrypt({key:privateKey,oaepHash:'sha256',padding:c.constants.RSA_PKCS1_OAEP_PADDING},Buffer.from(e.key,'base64'));
 const decrypt=c.createDecipheriv('aes-256-gcm',key,Buffer.from(e.iv,'base64'));decrypt.setAuthTag(Buffer.from(e.tag,'base64'));
 assert.deepEqual(JSON.parse(Buffer.concat([decrypt.update(Buffer.from(e.body,'base64')),decrypt.final()])),data);
 const changed=Buffer.from(e.body,'base64');changed[0]^=1;const reject=c.createDecipheriv('aes-256-gcm',key,Buffer.from(e.iv,'base64'));reject.setAuthTag(Buffer.from(e.tag,'base64'));reject.update(changed);assert.throws(()=>reject.final());
});
