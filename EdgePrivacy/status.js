chrome.privacy.network.webRTCIPHandlingPolicy.get({},result=>{
  document.getElementById('v').textContent=result?.value==='disable_non_proxied_udp'?'Edge 报告已限制非代理 UDP':'当前没有启用限制，请检查其他扩展或管理员策略。';
});
