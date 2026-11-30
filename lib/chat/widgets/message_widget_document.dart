import 'dart:convert';

import 'message_widget_policy.dart';

/// Name of the JavaScript channel the widget bootstrap posts to.
const String messageWidgetBridgeName = 'MithkaWidgetBridge';

/// The widget's content security policy. A widget is offline by contract:
/// nothing may be fetched, framed, submitted or loaded except inline code,
/// inline styles and data: images. eval and WebAssembly stay blocked; they
/// are the usual first step of a renderer exploit.
const String messageWidgetContentSecurityPolicy =
    "default-src 'none'; script-src 'unsafe-inline'; "
    "style-src 'unsafe-inline'; img-src data:; font-src 'none'; "
    "connect-src 'none'; media-src 'none'; object-src 'none'; "
    "frame-src 'none'; child-src 'none'; worker-src 'none'; "
    "manifest-src 'none'; form-action 'none'; base-uri 'none'";

/// Initial state handed to the bootstrap script.
class MessageWidgetBootstrap {
  const MessageWidgetBootstrap({
    required this.nonce,
    required this.isForward,
    required this.chatType,
    required this.viewer,
    required this.publicData,
    required this.chatData,
    required this.colorScheme,
    required this.themeParams,
    required this.cssVariables,
    required this.safeArea,
    required this.canRequest,
    required this.canRequestInBackground,
    this.storage = const {},
  });

  final String nonce;
  final bool isForward;
  final String? chatType;
  final Map<String, Object?>? viewer;
  final String? publicData;
  final String? chatData;
  final String colorScheme;
  final Map<String, String> themeParams;
  final Map<String, String> cssVariables;
  final Map<String, num> safeArea;
  final bool canRequest;
  final bool canRequestInBackground;

  /// Web Storage restored for this message: `{local: {...}, session: {...}}`.
  final Map<String, Map<String, String>> storage;

  Map<String, Object?> toJson() => {
    'nonce': nonce,
    'isForward': isForward,
    'chatType': chatType,
    'viewer': viewer,
    'publicData': publicData,
    'chatData': chatData,
    'colorScheme': colorScheme,
    'themeParams': themeParams,
    'cssVariables': cssVariables,
    'safeArea': safeArea,
    'canRequest': canRequest,
    'canBackground': canRequestInBackground,
    'storage': storage,
  };
}

/// JSON that is safe to embed in an inline `<script>` element or pass to
/// `runJavaScript`.
String messageWidgetScriptJson(Object? value) => jsonEncode(value)
    .replaceAll('<', r'\u003c')
    .replaceAll('>', r'\u003e')
    .replaceAll('&', r'\u0026')
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// The complete document loaded into the widget WebView.
String buildMessageWidgetDocument(
  String widgetHtml,
  MessageWidgetBootstrap bootstrap,
) {
  final config = messageWidgetScriptJson(bootstrap.toJson());
  return '<!DOCTYPE html><html><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" '
      'content="$messageWidgetContentSecurityPolicy">'
      '<meta http-equiv="x-dns-prefetch-control" content="off">'
      '<meta name="referrer" content="no-referrer">'
      '<meta name="viewport" content="width=device-width, initial-scale=1, '
      'maximum-scale=1, user-scalable=no">'
      '<style>$_defaultStyles</style>'
      '<script>(function(){var cfg=$config;$_bootstrapScript})();</script>'
      '</head><body>${neutralizeMessageWidgetHtml(widgetHtml)}</body></html>';
}

// Zero-specificity defaults (:where) so any rule of the widget wins.
const String _defaultStyles =
    ':where(html){color-scheme:var(--tg-color-scheme);'
    '-webkit-text-size-adjust:100%;overflow:hidden;}'
    ':where(body){margin:0;padding:var(--tg-text-padding);'
    'padding-bottom:calc(8px + var(--tg-content-safe-area-inset-bottom));'
    'overflow:hidden;background:transparent;'
    'color:var(--tg-theme-text-color);'
    'font-size:var(--tg-text-font-size);'
    'line-height:var(--tg-text-line-height);'
    'font-family:system-ui,-apple-system,sans-serif;'
    '-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;'
    '-webkit-tap-highlight-color:transparent;overflow-wrap:anywhere;}'
    ':where(a){color:var(--tg-theme-link-color);}'
    ':where(h1,h2,h3,h4,h5,h6){margin:.4em 0 .3em;line-height:1.25;}'
    ':where(p,ul,ol,dl,pre,blockquote,table,figure){margin:.4em 0;}'
    ':where(hr){border:0;'
    'border-top:1px solid var(--tg-theme-section-separator-color);}'
    ':where(table){border-collapse:collapse;}'
    ':where(td,th){padding:4px 6px;text-align:start;'
    'border-bottom:1px solid var(--tg-theme-section-separator-color);}'
    ':where(pre,code,kbd){font-family:ui-monospace,monospace;}'
    ':where(blockquote){margin-left:0;margin-right:0;padding-left:10px;'
    'border-left:3px solid var(--tg-theme-accent-text-color);}'
    ':where(button){background:var(--tg-button-bg);'
    'color:var(--tg-button-text);border:0;'
    'border-radius:var(--tg-button-radius);font:var(--tg-button-font);'
    'padding:var(--tg-button-padding);min-height:var(--tg-button-height);}'
    ':where(button:active){opacity:var(--tg-button-pressed-opacity);}'
    ':where(button:disabled){opacity:var(--tg-button-disabled-opacity);}';

// The bootstrap runs before any widget code. It captures every primitive it
// relies on, so later widget changes to prototypes cannot subvert it, and it
// never treats a value posted back by widget code as authority: the app
// re-checks taps, limits and URLs natively.
const String _bootstrapScript = r'''
var W=window,D=document,R=Reflect,apply=R.apply,defineProp=Object.defineProperty,freeze=Object.freeze,
getDesc=Object.getOwnPropertyDescriptor,keysOf=Object.keys,hasOwn=Object.prototype.hasOwnProperty,
stringify=JSON.stringify,setT=W.setTimeout,Promise_=W.Promise,TypeError_=W.TypeError,Error_=W.Error,
encoder=new W.TextEncoder();
function lock(obj,name,value){try{defineProp(obj,name,{value:value,writable:false,configurable:false,enumerable:false});}catch(e){}}
function getter(proto,name){var d=getDesc(proto,name);return d&&d.get;}
function setter(proto,name){var d=getDesc(proto,name);return d&&d.set;}
function bytes(s){return encoder.encode(s).length;}

// Bridge to the app.
var channel=null;
function post(msg){
  if(!channel){var c=W.MithkaWidgetBridge;if(c&&typeof c.postMessage==='function'){channel={o:c,f:c.postMessage};}}
  if(!channel)return false;
  msg.nonce=cfg.nonce;
  try{apply(channel.f,channel.o,[stringify(msg)]);return true;}catch(e){return false;}
}

// Network, navigation, dialogs and device APIs are out of profile 1.
function NetworkDisabledError(message){var e=new Error_(message||'Network access is disabled in widgets');e.name='NetworkDisabledError';return e;}
function noNetwork(){throw NetworkDisabledError();}
['fetch','XMLHttpRequest','WebSocket','EventSource','RTCPeerConnection','webkitRTCPeerConnection',
 'RTCSessionDescription','RTCIceCandidate','RTCDataChannel','Worker','SharedWorker','ServiceWorker',
 'BroadcastChannel','WebTransport','importScripts','Request','PresentationRequest'].forEach(function(n){lock(W,n,noNetwork);});
lock(W,'NetworkDisabledError',NetworkDisabledError);
['indexedDB','caches','openDatabase','cookieStore','Notification','webkitNotifications','external','sidebar'].forEach(function(n){lock(W,n,undefined);});
var nav=W.navigator;
['sendBeacon','clipboard','share','canShare','vibrate','geolocation','mediaDevices','credentials','bluetooth','usb',
 'serial','hid','storage','serviceWorker','permissions','registerProtocolHandler','requestMIDIAccess',
 'requestMediaKeySystemAccess','getUserMedia','webkitGetUserMedia','wakeLock','xr','locks','connection'].forEach(function(n){lock(nav,n,undefined);});
lock(W,'alert',function(){});lock(W,'print',function(){});
lock(W,'confirm',function(){return false;});lock(W,'prompt',function(){return null;});
try{defineProp(D,'cookie',{get:function(){return '';},set:function(){},configurable:false});}catch(e){}

// Web Storage: a per-message area of 4 KB, mirrored to the app. The WebView's
// own storage is never used, so widgets cannot read one another's data.
function makeStorage(kind,initial){
  var data={},ks=keysOf(initial||{});
  for(var i=0;i<ks.length;i++){data[ks[i]]=String(initial[ks[i]]);}
  function size(d){var t=0,k=keysOf(d);for(var j=0;j<k.length;j++){t+=bytes(k[j])+bytes(d[k[j]]);}return t;}
  function sync(){post({type:'storage',kind:kind,data:data});}
  var api={
    getItem:function(k){k=String(k);return apply(hasOwn,data,[k])?data[k]:null;},
    setItem:function(k,v){k=String(k);v=String(v);var next=Object.assign({},data);next[k]=v;
      if(size(next)>4096){var e=new Error_('Widget storage is limited to 4 KB');e.name='QuotaExceededError';throw e;}
      data=next;sync();},
    removeItem:function(k){k=String(k);if(apply(hasOwn,data,[k])){delete data[k];sync();}},
    clear:function(){data={};sync();},
    key:function(i){var k=keysOf(data);return i>=0&&i<k.length?k[i]:null;}
  };
  defineProp(api,'length',{get:function(){return keysOf(data).length;}});
  return freeze(api);
}
lock(W,'localStorage',makeStorage('local',cfg.storage&&cfg.storage.local));
lock(W,'sessionStorage',makeStorage('session',cfg.storage&&cfg.storage.session));

// Nested browsing contexts would hand the widget a fresh realm with intact
// network APIs. Static tags are neutralized by the app; here every DOM
// insertion path strips them before the node is connected.
var FORBIDDEN='iframe,frame,frameset,object,embed,portal,fencedframe,applet,meta,link,base';
var NodeP=W.Node.prototype,ElementP=W.Element.prototype,DocP=W.Document.prototype,FragP=W.DocumentFragment.prototype;
var nodeTypeOf=getter(NodeP,'nodeType'),parentOf=getter(NodeP,'parentNode'),firstChildOf=getter(NodeP,'firstChild'),
matchesFn=ElementP.matches,qsaFn=ElementP.querySelectorAll,fragQsaFn=FragP.querySelectorAll,removeFn=ElementP.remove,
listLen=getter(W.NodeList.prototype,'length'),listItem=W.NodeList.prototype.item,
createElementFn=DocP.createElement,createFragFn=DocP.createDocumentFragment,createCommentFn=DocP.createComment,
templateContent=getter(W.HTMLTemplateElement.prototype,'content'),innerHTMLDesc=getDesc(ElementP,'innerHTML'),
outerHTMLDesc=getDesc(ElementP,'outerHTML'),namespaceOf=getter(ElementP,'namespaceURI'),
localNameOf=getter(ElementP,'localName'),parentElementOf=getter(NodeP,'parentElement'),
textContentSet=setter(NodeP,'textContent'),appendChildFn=NodeP.appendChild,
replaceChildrenFn=ElementP.replaceChildren,replaceWithFn=ElementP.replaceWith,beforeFn=ElementP.before,
afterFn=ElementP.after,prependFn=ElementP.prepend,appendFn=ElementP.append;
function scrub(node){
  if(node===null||typeof node!=='object')return node;
  var type;try{type=apply(nodeTypeOf,node,[]);}catch(e){return node;}
  if(type===1&&apply(matchesFn,node,[FORBIDDEN]))return apply(createCommentFn,D,['']);
  if(type===1||type===11){
    var list=apply(type===1?qsaFn:fragQsaFn,node,[FORBIDDEN]),n=apply(listLen,list,[]);
    for(var i=n-1;i>=0;i--){apply(removeFn,apply(listItem,list,[i]),[]);}
  }
  return node;
}
function wrapNode(proto,name,firstOnly){
  var orig=proto&&proto[name];if(typeof orig!=='function')return;
  lock(proto,name,function(){
    var a=[];for(var i=0;i<arguments.length;i++){a.push(firstOnly&&i>0?arguments[i]:scrub(arguments[i]));}
    return apply(orig,this,a);});
}
wrapNode(NodeP,'appendChild');wrapNode(NodeP,'insertBefore',true);wrapNode(NodeP,'replaceChild',true);
[ElementP,DocP,FragP,W.CharacterData.prototype,W.DocumentType.prototype].forEach(function(p){
  ['append','prepend','before','after','replaceWith','replaceChildren','moveBefore'].forEach(function(n){wrapNode(p,n);});
});
wrapNode(ElementP,'insertAdjacentElement');
(function(){var p=W.Range.prototype,ins=p.insertNode,sur=p.surroundContents,ccf=p.createContextualFragment;
  lock(p,'insertNode',function(n){return apply(ins,this,[scrub(n)]);});
  lock(p,'surroundContents',function(n){return apply(sur,this,[scrub(n)]);});
  lock(p,'createContextualFragment',function(h){return scrub(apply(ccf,this,[h]));});})();
// HTML strings are parsed inertly in a template, scrubbed, then inserted.
var SVG_NS='http://www.w3.org/2000/svg',RAW_TEXT={script:1,style:1,textarea:1,title:1,xmp:1,noscript:1};
function fragmentFor(context,html){
  var t=apply(createElementFn,D,['template']),svg=!!context&&apply(namespaceOf,context,[])===SVG_NS;
  apply(innerHTMLDesc.set,t,[svg?'<svg>'+String(html)+'</svg>':String(html)]);
  var frag=scrub(apply(templateContent,t,[]));
  if(!svg)return frag;
  var wrapper=apply(firstChildOf,frag,[]),out=apply(createFragFn,D,[]),child;
  while(wrapper&&(child=apply(firstChildOf,wrapper,[]))){apply(appendChildFn,out,[child]);}
  return out;
}
defineProp(ElementP,'innerHTML',{configurable:false,enumerable:true,get:innerHTMLDesc.get,set:function(v){
  var name=apply(localNameOf,this,[]),svg=apply(namespaceOf,this,[])===SVG_NS;
  if(RAW_TEXT[name]&&!svg){apply(textContentSet,this,[String(v)]);return;}
  if(name==='template'&&!svg){apply(innerHTMLDesc.set,this,[String(v)]);scrub(apply(templateContent,this,[]));return;}
  apply(replaceChildrenFn,this,[fragmentFor(this,v)]);}});
defineProp(ElementP,'outerHTML',{configurable:false,enumerable:true,get:outerHTMLDesc.get,set:function(v){
  apply(replaceWithFn,this,[fragmentFor(apply(parentElementOf,this,[]),v)]);}});
lock(ElementP,'insertAdjacentHTML',function(pos,html){
  var p=String(pos).toLowerCase(),outside=p==='beforebegin'||p==='afterend';
  var f=fragmentFor(outside?apply(parentElementOf,this,[]):this,html);
  if(p==='beforebegin')apply(beforeFn,this,[f]);else if(p==='afterbegin')apply(prependFn,this,[f]);
  else if(p==='beforeend')apply(appendFn,this,[f]);else if(p==='afterend')apply(afterFn,this,[f]);
  else throw new W.DOMException('Invalid position','SyntaxError');});
if(typeof ElementP.setHTMLUnsafe==='function')lock(ElementP,'setHTMLUnsafe',function(h){this.innerHTML=h;});
if(typeof ElementP.setHTML==='function')lock(ElementP,'setHTML',function(h){this.innerHTML=h;});
(function(){var bodySet=setter(DocP,'body'),bodyGet=getter(DocP,'body');
  if(bodySet)defineProp(DocP,'body',{configurable:false,get:bodyGet,set:function(b){apply(bodySet,this,[scrub(b)]);}});})();
['write','writeln','open'].forEach(function(n){lock(DocP,n,function(){});});
lock(DocP,'execCommand',function(){return false;});
lock(ElementP,'attachShadow',function(){throw new TypeError_('Shadow DOM is not supported in widgets');});
lock(W,'customElements',undefined);lock(W,'WebAssembly',undefined);
[W.HTMLIFrameElement,W.HTMLFrameElement,W.HTMLObjectElement,W.HTMLEmbedElement].forEach(function(C){
  if(!C)return;
  ['contentWindow','contentDocument'].forEach(function(n){try{defineProp(C.prototype,n,{get:function(){return null;},configurable:false});}catch(e){}});
  lock(C.prototype,'getSVGDocument',function(){return null;});
});
// Backstop for anything the wrappers missed.
new W.MutationObserver(function(records){
  for(var i=0;i<records.length;i++){var added=records[i].addedNodes;
    for(var j=0;j<added.length;j++){var n=added[j];
      if(n&&apply(nodeTypeOf,n,[])===1&&apply(parentOf,n,[])){
        if(apply(matchesFn,n,[FORBIDDEN]))apply(removeFn,n,[]);else scrub(n);}}}
}).observe(D,{childList:true,subtree:true});

// Taps: a trusted click unlocks one call during its dispatch. The app checks
// a native tap as well; this only reproduces the widget-side contract.
var tapOpen=false;
W.addEventListener('click',function(e){if(e.isTrusted){tapOpen=true;setT(function(){tapOpen=false;},0);}},true);
function takeTap(){if(!tapOpen)return false;tapOpen=false;return true;}

// Links never navigate; https links go through the app on a tap.
var TG_HOSTS=['t.me','telegram.me','telegram.dog'];
function parseHttps(url){
  if(typeof url!=='string'||!url.length||url.length>256)return null;
  var u;try{u=new W.URL(url);}catch(e){return null;}
  if(u.protocol!=='https:'||u.username||u.password||!u.hostname)return null;return u;
}
function isTelegramHost(h){h=h.toLowerCase();for(var i=0;i<TG_HOSTS.length;i++){var t=TG_HOSTS[i];if(h===t||h.slice(-t.length-1)==='.'+t)return true;}return false;}
function openLink(url){var u=parseHttps(url);if(!u||isTelegramHost(u.hostname))throw new TypeError_('Invalid link');if(takeTap())post({type:'openLink',url:url});}
function openTelegramLink(url){var u=parseHttps(url);if(!u||!isTelegramHost(u.hostname))throw new TypeError_('Invalid Telegram link');if(takeTap())post({type:'openTelegramLink',url:url});}
function routeLink(url){var u=parseHttps(url);if(!u)return;try{if(isTelegramHost(u.hostname))openTelegramLink(url);else openLink(url);}catch(e){}}
D.addEventListener('click',function(e){
  var t=e.target;while(t&&t.nodeType!==1)t=t.parentNode;
  var a=t&&t.closest?t.closest('a[href],area[href]'):null;if(!a)return;
  e.preventDefault();var href=a.getAttribute('href')||'';if(href.charAt(0)==='#')return;
  if(e.isTrusted)routeLink(a.href);
},true);
lock(W,'open',function(url){if(url!=null)routeLink(String(url));return null;});
D.addEventListener('submit',function(e){e.preventDefault();},true);

// Visibility.
var active=true;
try{defineProp(D,'hidden',{get:function(){return !active;},configurable:false});
    defineProp(D,'visibilityState',{get:function(){return active?'visible':'hidden';},configurable:false});}catch(e){}

// Events.
var EVENTS={chatDataChanged:1,publicDataChanged:1,themeChanged:1,activated:1,deactivated:1,contentSafeAreaChanged:1};
var handlers={};
function fire(type){var list=(handlers[type]||[]).slice();
  for(var i=0;i<list.length;i++){try{apply(list[i],TW,[]);}catch(err){(function(e){setT(function(){throw e;},0);})(err);}}}

// Requests.
var pending={},seq=0,inFlight=false;
function requestError(code){var e=new Error_(code);e.name='WidgetRequestError';e.code=code;return e;}
function request(data,options){
  if(typeof data!=='string'||bytes(data)<1||bytes(data)>64)throw new TypeError_('Request data must be 1-64 bytes');
  var tap=takeTap();
  if(!cfg.canRequest||(options&&options.wallet))return Promise_.reject(requestError('NOT_ALLOWED'));
  if(!tap&&!cfg.canBackground)return Promise_.reject(requestError('NOT_ALLOWED'));
  if(inFlight)return Promise_.reject(requestError('BUSY'));
  var id=++seq;inFlight=true;
  return new Promise_(function(resolve,reject){
    pending[id]={resolve:resolve,reject:reject};
    if(!post({type:'request',id:id,data:data,tap:tap})){delete pending[id];inFlight=false;reject(requestError('FAILED'));}
  });
}
function copyText(text){
  if(typeof text!=='string'||text.length<1||text.length>256)throw new TypeError_('Text must be 1-256 characters');
  if(takeTap())post({type:'copy',text:text});
}

// Haptics.
var IMPACT={light:1,medium:1,heavy:1,rigid:1,soft:1},NOTIFY={error:1,success:1,warning:1};
var haptics=freeze({
  impactOccurred:function(s){if(!IMPACT[s])throw new TypeError_('Unknown impact style');post({type:'haptic',kind:'impact',style:s});return haptics;},
  notificationOccurred:function(s){if(!NOTIFY[s])throw new TypeError_('Unknown notification type');post({type:'haptic',kind:'notification',style:s});return haptics;},
  selectionChanged:function(){post({type:'haptic',kind:'selection'});return haptics;}
});

var state={publicData:cfg.publicData,chatData:cfg.chatData,colorScheme:cfg.colorScheme,
  themeParams:freeze(cfg.themeParams),safeArea:freeze(cfg.safeArea)};
function applyCss(vars){var s=D.documentElement.style,k=keysOf(vars||{});for(var i=0;i<k.length;i++){s.setProperty(k[i],vars[k[i]],'important');}}
applyCss(cfg.cssVariables);

var TW={
  profile:1,
  isProfileAtLeast:function(n){return typeof n==='number'&&n<=1;},
  isPreview:false,isForward:!!cfg.isForward,chatType:cfg.chatType==null?null:cfg.chatType,
  viewer:cfg.viewer?freeze(cfg.viewer):null,wallet:null,HapticFeedback:haptics,
  request:request,copyText:copyText,openLink:openLink,openTelegramLink:openTelegramLink,
  watchPublicData:function(){post({type:'watch',on:true});},
  unwatchPublicData:function(){post({type:'watch',on:false});},
  setResizeAnchor:function(edge){if(edge!=='top'&&edge!=='bottom')throw new TypeError_('Edge must be top or bottom');post({type:'anchor',edge:edge});},
  ready:function(){post({type:'ready'});},
  onEvent:function(type,fn){if(!EVENTS[type]||typeof fn!=='function')return;var l=handlers[type]||(handlers[type]=[]);if(l.length<16&&l.indexOf(fn)<0)l.push(fn);},
  offEvent:function(type,fn){var l=handlers[type];if(!l)return;var i=l.indexOf(fn);if(i>=0)l.splice(i,1);},
  onTheme:function(fn){TW.onEvent('themeChanged',fn);}
};
['publicData','chatData','colorScheme','themeParams'].forEach(function(k){defineProp(TW,k,{enumerable:true,get:function(){return state[k];}});});
defineProp(TW,'theme',{get:function(){return state.colorScheme;}});
defineProp(TW,'contentSafeAreaInset',{enumerable:true,get:function(){return state.safeArea;}});
defineProp(TW,'isActive',{enumerable:true,get:function(){return active;}});
lock(W,'TelegramWidget',freeze(TW));

// Messages from the app, installed before widget code and not replaceable.
lock(W,'__mithkaWidgetDeliver',function(msg){
  if(!msg||msg.nonce!==cfg.nonce)return;
  switch(msg.type){
    case 'answer':var p=pending[msg.id];if(!p)return;delete pending[msg.id];inFlight=false;
      if(msg.code)p.reject(requestError(msg.code));else p.resolve(freeze({result:msg.result==null?null:String(msg.result)}));break;
    case 'state':
      var chatChanged='chatData' in msg&&msg.chatData!==state.chatData,publicChanged='publicData' in msg&&msg.publicData!==state.publicData;
      if(chatChanged)state.chatData=msg.chatData;if(publicChanged)state.publicData=msg.publicData;
      if(chatChanged)fire('chatDataChanged');if(publicChanged)fire('publicDataChanged');break;
    case 'theme':state.colorScheme=msg.colorScheme;state.themeParams=freeze(msg.themeParams);applyCss(msg.cssVariables);fire('themeChanged');break;
    case 'safeArea':state.safeArea=freeze(msg.safeArea);applyCss(msg.cssVariables);fire('contentSafeAreaChanged');break;
    case 'active':if(active===!!msg.value)return;active=!!msg.value;
      try{D.dispatchEvent(new W.Event('visibilitychange'));}catch(e){}fire(active?'activated':'deactivated');break;
  }
});

// Content height for automatic sizing.
var lastHeight=-1;
function measure(){var b=D.body;if(!b)return;var r=b.getBoundingClientRect(),cs=W.getComputedStyle(b);
  var h=Math.ceil(r.height+(parseFloat(cs.marginTop)||0)+(parseFloat(cs.marginBottom)||0));
  if(h!==lastHeight){lastHeight=h;post({type:'height',value:h});}}
D.addEventListener('DOMContentLoaded',function(){
  try{new W.ResizeObserver(measure).observe(D.body);}catch(e){}
  measure();setT(function(){post({type:'ready'});},0);
});
''';
