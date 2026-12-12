import { common } from "@kit.AbilityKit";
import { util } from "@kit.ArkTS";
import { fileIo as fs } from "@kit.CoreFileKit";
import { GrantKeyPair, fingerprint, grantKeyPair, wrapGrant, unwrapGrant, utf8, transformMedia } from "./CloudStorage/AlbumCipher";
import { AlbumKeyStore } from "./CloudStorage/AlbumKeyStore";

// The same CryptoKit fixtures are used in Tests/Android/AlbumCipherTest.kt.
export async function verifyCrypto(context: common.UIAbilityContext): Promise<void> {
    let step = "iPhone device vector";
    try {
      const base64=new util.Base64Helper();
      const key = new Uint8Array(32);
      const privateKey = new Uint8Array(32);
      for(let i=0;i<32;i++){key[i]=i;privateKey[i]=32+i;}
      const pair:GrantKeyPair={publicKey:base64.decodeSync("NYBy1jZYgNGu6jKa35EhODhR7SGijjt16WXQ0s0WYlQ="),privateKey:privateKey};
      const envelope=base64.decodeSync("P34KPgnZAjJmpkpwS9svW+L/cw1uiCQzIaUAwRO6dxkyEsZiaUhY59W/2mO2UG5FBn6a+KmJhwztjVgbB8i2DjG4LZYD4PDUKMJJ7Hs5Rr0=");
      const id=await fingerprint(key);
      await unwrapGrant(envelope,pair,utf8("grant/interop"),id);
      let rejected=false;
      try{await unwrapGrant(envelope,pair,utf8("wrong/info"),id);}catch{rejected=true;}
      if(!rejected){throw new Error("wrong grant context accepted");}
      step = "device round trip";
      const generated=await grantKeyPair();
      await unwrapGrant(await wrapGrant(key,generated.publicKey,utf8("test")),generated,utf8("test"),id);
      step = "iPhone media vector";
      const dir=context.cacheDir;
      const input=dir+"/plain.bin",output=dir+"/sealed.bin",opened=dir+"/opened.bin";
      for(const path of [input,output,opened]){try{fs.unlinkSync(path);}catch{}}
      const file=fs.openSync(input,fs.OpenMode.CREATE|fs.OpenMode.WRITE_ONLY);
      const plain=new Uint8Array(1048577).fill(106);
      fs.writeSync(file.fd,plain.buffer);fs.closeSync(file);
      const size=await transformMedia(input,output,plain.length,key,"media/interop/a/b/original",false);
      const encrypted=new ArrayBuffer(size),cipher=fs.openSync(output,fs.OpenMode.READ_ONLY);
      fs.readSync(cipher.fd,encrypted);fs.closeSync(cipher);
      if(await fingerprint(new Uint8Array(encrypted))!=="379b7e75d4bc19e029143a6d7efcd6f3cce2e008580415ccfa613ded43c1f4ae"){throw new Error("media vector mismatch");}
      step = "media round trip";
      await transformMedia(output,opened,size,key,"media/interop/a/b/original",true);
      const clear=new ArrayBuffer(plain.length),result=fs.openSync(opened,fs.OpenMode.READ_ONLY);
      fs.readSync(result.fd,clear);fs.closeSync(result);
      if(!new Uint8Array(clear).every((byte:number)=>byte===106)){throw new Error("media round trip mismatch");}
      step = "tampered media";
      rejected=false;
      fs.unlinkSync(opened);
      const damaged=new Uint8Array(encrypted);
      damaged[damaged.length-1]^=1;
      const corrupted=fs.openSync(output,fs.OpenMode.WRITE_ONLY|fs.OpenMode.TRUNC);
      fs.writeSync(corrupted.fd,damaged.buffer);fs.closeSync(corrupted);
      try{await transformMedia(output,opened,size,key,"media/interop/a/b/original",true);}catch{rejected=true;}
      if(!rejected){throw new Error("tampered frame accepted");}
      if(fs.accessSync(opened)){throw new Error("failed decryption left a partial output");}
      step = "protected key storage";
      const store=new AlbumKeyStore("https://crypto-vector.example/friend-albums");
      const album="43c67e81-da44-4c53-a3f3-213bf0aee248";
      const restored=!!await store.key(album,id);
      await store.install(album,id,key);
      if(await fingerprint((await store.key(album,id))!)!==id){throw new Error("stored key mismatch");}
      rejected=false;
      try{await store.verify(album,null);}catch{rejected=true;}
      if(!rejected){throw new Error("protected album downgraded");}
      console.info(restored?"TWELVE_CRYPTO_PASS_RESTORED":"TWELVE_CRYPTO_PASS_CREATED");
    }catch(e){console.error("TWELVE_CRYPTO_FAIL "+step+" "+JSON.stringify(e)+" "+(e as Error).message);}
  }
