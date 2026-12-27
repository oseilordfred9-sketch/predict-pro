import crypto from "node:crypto";
import { createClient } from "@supabase/supabase-js";
const json=(status,body)=>({statusCode:status,headers:{"Content-Type":"application/json"},body:JSON.stringify(body)});
function validSignature(raw,headers,secret){
 const legacy=headers["x-paystack-signature"];
 const current=headers["paystack-signature"];
 const expected=crypto.createHmac("sha512",secret).update(raw).digest("hex");
 if(legacy&&safeEqual(legacy,expected))return true;
 if(current){const matches=[...current.matchAll(/v1=([^,]+)/g)].map(x=>x[1].split(":").pop());return matches.some(s=>safeEqual(s,expected))}
 return false;
}
function safeEqual(a,b){try{const x=Buffer.from(a,"hex"),y=Buffer.from(b,"hex");return x.length===y.length&&crypto.timingSafeEqual(x,y)}catch{return false}}
export async function handler(event){
 if(event.httpMethod!=="POST")return json(405,{error:"Method not allowed"});
 const raw=event.body||"";
 if(!validSignature(raw,event.headers||{},process.env.PAYSTACK_SECRET_KEY||""))return json(401,{error:"Invalid webhook signature"});
 try{
  const payload=JSON.parse(raw);if(payload.event!=="charge.success")return json(200,{received:true});
  const reference=payload.data?.reference;if(!reference)return json(400,{error:"Missing reference"});
  const verify=await fetch(`https://api.paystack.co/transaction/verify/${encodeURIComponent(reference)}`,{headers:{Authorization:`Bearer ${process.env.PAYSTACK_SECRET_KEY}`}});
  const v=await verify.json();if(!verify.ok||!v.status||v.data?.status!=="success")return json(400,{error:"Transaction not verified"});
  const admin=createClient(process.env.SUPABASE_URL,process.env.SUPABASE_SERVICE_ROLE_KEY);
  const {error}=await admin.rpc("fulfill_paystack_purchase",{p_reference:reference,p_amount_kobo:v.data.amount,p_currency:v.data.currency});
  if(error)throw error;
  return json(200,{received:true});
 }catch(e){return json(500,{error:e.message||"Webhook processing failed"})}
}
