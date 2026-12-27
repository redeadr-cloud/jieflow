async function apply() {
  try{
    const property=chrome.privacy.network.webRTCIPHandlingPolicy;
    const result=await property.get({});
    if(result.levelOfControl==='controllable_by_this_extension'||result.levelOfControl==='controlled_by_this_extension'){
      await property.set({value:'disable_non_proxied_udp',scope:'regular'});
    }
    const after=await property.get({});
    await chrome.action.setBadgeText({text:after.value==='disable_non_proxied_udp'?'ON':'!'});
  }catch(e){await chrome.action.setBadgeText({text:'!'})}
}
async function refreshBadge() {
  try {
    const current=await chrome.privacy.network.webRTCIPHandlingPolicy.get({});
    await chrome.action.setBadgeText({text:current.value==='disable_non_proxied_udp'?'ON':'!'});
  } catch(e) { await chrome.action.setBadgeText({text:'!'}); }
}
chrome.privacy.network.webRTCIPHandlingPolicy.onChange.addListener(refreshBadge);
chrome.runtime.onInstalled.addListener(apply);
chrome.runtime.onStartup.addListener(apply);
apply();
