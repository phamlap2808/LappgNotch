"""Model giả cho phần tự kiểm tra với Hermes thật: gọi todo_list hai lần rồi trả lời."""
import json,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
class H(BaseHTTPRequestHandler):
    def log_message(s,*a):pass
    def out(s,b,t="application/json"):
        s.send_response(200);s.send_header("Content-Type",t);s.send_header("Content-Length",str(len(b)));s.end_headers();s.wfile.write(b)
    def do_GET(s): s.out(json.dumps({"object":"list","data":[{"id":"fake","object":"model","context_length":200000}]}).encode())
    def do_POST(s):
        r=json.loads(s.rfile.read(int(s.headers["Content-Length"]))); ms=r.get("messages",[])
        tools=[t["function"]["name"] for t in r.get("tools",[])]
        n=sum(m["role"]=="tool" for m in ms)
        if "tool_call" in tools and n<2:
            st=["in_progress","pending"] if n==0 else ["completed","in_progress"]
            time.sleep(.3)
            m={"role":"assistant","content":None,"tool_calls":[{"index":0,"id":f"c{n}","type":"function","function":{"name":"tool_call","arguments":json.dumps({"name":"todo_list","arguments":{"todos":[{"id":"1","content":"Đọc mã nguồn","status":st[0]},{"id":"2","content":"Viết plugin","status":st[1]}]}})}}]};f="tool_calls"
        else:
            if tools: time.sleep(1)
            m={"role":"assistant","content":"Đã viết xong plugin."};f="stop"
        u={"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}
        b={"id":"x","created":1,"model":"fake"}
        if r.get("stream"):
            s.out(("data: "+json.dumps({**b,"object":"chat.completion.chunk","choices":[{"index":0,"delta":m,"finish_reason":None}]})+"\n\ndata: "+json.dumps({**b,"object":"chat.completion.chunk","choices":[{"index":0,"delta":{},"finish_reason":f}],"usage":u})+"\n\ndata: [DONE]\n\n").encode(),"text/event-stream")
        else: s.out(json.dumps({**b,"object":"chat.completion","choices":[{"index":0,"message":m,"finish_reason":f}],"usage":u}).encode())
ThreadingHTTPServer(("127.0.0.1",8931),H).serve_forever()
