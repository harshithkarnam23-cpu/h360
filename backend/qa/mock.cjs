const db=new Map(),ages=[0,0,1,30,60,120,121]
require('http').createServer(async (req,res)=>{
let data='';for await(const s of req)data+=s
const q=JSON.parse(data)
let result={},status=200
if(q.TransactItems){
 const row=q.TransactItems[1].Put.Item,id=row.pk.S+"|"+row.sk.S
 const closed=row.pk.S==='closed'
 if(closed || db.has(id)){
 status=400
 result={__type:'com.amazonaws.dynamodb.v20120810#TransactionCanceledException',message:'fixture',CancellationReasons:closed?[{Code:'ConditionalCheckFailed'},{Code:'None'}]:[{Code:'None'},{Code:'ConditionalCheckFailed'}]}
 }else db.set(id,row)
}else if(q.TableName==="counters"){result={Item:{status:{S:"OPEN"},counter_id:{S:"open"},meal:{S:"lunch"}}}
}else if(q.Key){const id=q.Key.pk.S+"|"+q.Key.sk.S;const Item=structuredClone(db.get(id));if(Item && id==="open|fixture0")Item.scanned_epoch.N=String(Math.floor(Date.now()/1000)-ages.shift());result={Item}}
else status=500
res.writeHead(status,{'content-type':'application/x-amz-json-1.0'});res.end(JSON.stringify(result))
}).listen(18765,'127.0.0.1')
process.on('SIGTERM',()=>{console.log('Rows',db.size);process.exit()})
