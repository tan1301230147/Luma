from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
import json,time
class Mock(BaseHTTPRequestHandler):
 def do_POST(self):
  data=json.loads(self.rfile.read(int(self.headers["content-length"])))
  print(self.path,json.dumps(data,ensure_ascii=False)[:1800],flush=True)
  if 'denied' in str(data) or 'wrong' in self.headers.get('Authorization',''):
   return self.send_error(401)
  self.send_response(200)
  self.send_header('x-request-id','mock-'+str(time.time_ns()))
  self.send_header('Content-Type','text/event-stream')
  self.end_headers()
  if self.path.endswith("/responses"):
   from responses import responses
   return responses(self)
  def emit(delta,reason=None):
   d=dict(id='chatcmpl-test',created=100,object='chat.completion.chunk',model='demo',choices=[dict(index=0,delta=delta,finish_reason=reason)])
   self.wfile.write(('data: '+json.dumps(d)+'\n\n').encode());self.wfile.flush()
  if "slow" in str(data.get("messages",[])[-1:]):time.sleep(5)
  emit({'role':'assistant'})
  msgs=data.get('messages',[])
  if 'longstream' in str(msgs[-1:]):
   for i in range(1,121):
    emit({'content':f'{i:03}  流式输出测试，阅读上方内容时应保持当前位置。\n\n'});time.sleep(.22)
   emit({},'stop')
  elif 'markdown' in str(msgs[-1:]):
   for chunk in ['## Rust 示例\n\n**安全** 的加法，使用 `i32`。\n\n','- 输入两个整数\n- 返回计算结果\n\n','```rust\nfn add(a: i32, b: i32) -> i32 {\n    a + b\n}\n```\n\n','| 参数 | 值 |\n|---|---|\n| a | 20 |\n| b | 22 |\n\n> 合计为 **42**。']:
    emit({'content':chunk});time.sleep(.14)
   emit({},'stop')
  elif data.get('tools') and msgs and ('计算' in str(msgs[-1]) or '21*2' in str(msgs[-1])) and msgs[-1]['role']=='user':
   emit({'tool_calls':[{'index':0,'id':'call_a','type':'function','function':{'name':'calculate','arguments':'{"expression":"21*2"}'}}]})
   emit({},'tool_calls')
  else:
   for piece in (['21 × 2 = ','42。'] if '42' in str(msgs) else ['你好，','我是 Luma。','\n\n已连接到测试供应商，可以继续对话。']):
    emit({'content':piece});time.sleep(.12)
   emit({},'stop')
  if data.get('stream_options',{}).get('include_usage'):
   d=dict(id='chatcmpl-test',created=100,object='chat.completion.chunk',model=data['model'],choices=[],usage=dict(prompt_tokens=1200,completion_tokens=300,total_tokens=1500,prompt_tokens_details={'cached_tokens':900}))
   if 'legacy' in str(msgs[-1:]):d['usage']=dict(prompt_tokens=94,completion_tokens=157,total_tokens=251)
   self.wfile.write(('data: '+json.dumps(d)+'\n\n').encode())
  self.wfile.write(b'data: [DONE]\n\n')
ThreadingHTTPServer(('127.0.0.1',18783),Mock).serve_forever()


