import { createClient } from "@supabase/supabase-js";
const packages={regular:{amount:10000,credits:1},silver:{amount:30000,credits:4},gold:{amount:50000,credits:7}};
const json=(status,body)=>({statusCode:status,headers:{"Content-Type":"application/json"},body:JSON.stringify(body)});
export async function handler(event){
 if(event.httpMethod!=="POST")return json(405,{error:"Method not allowed"});
 try{
  const token=(event.headers.authorization||"").replace(/^Bearer\s+/i,"");
  if(!token)return json(401,{error:"Sign in first"});
  const admin=createClient(process.env.SUPABASE_URL,process.env.SUPABASE_SERVICE_ROLE_KEY);
  const {data:{user},error}=await admin.auth.getUser(token);if(error||!user)return json(401,{error:"Invalid session"});
  const {package:pkg}=JSON.parse(event.body||"{}");const item=packages[pkg];if(!item)return json(400,{error:"Invalid package"});
  const reference="PP_"+crypto.randomUUID().replace(/-/g,"");
  const {data:purchase,error:dbErr}=await admin.from("purchases").insert({user_id:user.id,package_code:pkg,amount_kobo:item.amount,credits:item.credits,reference,status:"pending"}).select().single();
  if(dbErr)throw dbErr;
  const response=await fetch("https://api.paystack.co/transaction/initialize",{method:"POST",headers:{"Authorization":`Bearer ${process.env.PAYSTACK_SECRET_KEY}`,"Content-Type":"application/json"},body:JSON.stringify({email:user.email,amount:item.amount,currency:"GHS",reference,callback_url:`${process.env.SITE_URL}/?payment=return`,metadata:{purchase_id:purchase.id,user_id:user.id,package:pkg,credits:item.credits},channels:["card","mobile_money","bank","ussd"]})});
  const result=await response.json();if(!response.ok||!result.status)throw new Error(result.message||"Paystack initialization failed");
  await admin.from("purchases").update({paystack_access_code:result.data.access_code}).eq("id",purchase.id);
  return json(200,{authorization_url:result.data.authorization_url});
 }catch(e){return json(500,{error:e.message||"Checkout error"})}
}
