def responses(self):
 import json
 def send(t,**kw):
  obj=dict(type=t,**kw)
  self.wfile.write(('event: '+t+'\ndata: '+json.dumps(obj)+'\n\n').encode());self.wfile.flush()
 msg=dict(id='msg_123',type='message',status='in_progress',role='assistant',content=[])
 resp=dict(id='resp_123',object='response',created_at=1750000000,model='demo',status='in_progress',output=[])
 send('response.created',response=resp)
 send('response.output_item.added',output_index=0,item=msg)
 part=dict(type='output_text',annotations=[],text='')
 send('response.content_part.added',output_index=0,item_id='msg_123',content_index=0,part=part)
 text='Responses 已连接。'
 send('response.output_text.delta',output_index=0,item_id='msg_123',content_index=0,delta=text)
 send('response.output_text.done',output_index=0,item_id='msg_123',content_index=0,text=text)
 part['text']=text
 send('response.content_part.done',output_index=0,item_id='msg_123',content_index=0,part=part)
 msg.update(status='completed',content=[part])
 send('response.output_item.done',output_index=0,item=msg)
 resp.update(status='completed',output=[msg],usage=dict(input_tokens=4,output_tokens=4,total_tokens=8,input_tokens_details=dict(cached_tokens=2,cache_write_tokens=1)))
 send('response.completed',response=resp)
