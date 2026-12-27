//
//  QMShim.swift — 注入到金币中心 H5 的控制脚本（CoinPilot 等价任务驱动）
//  策略：识别任务按钮 → 依服务端 Progress 判定完成 → 领奖 → 下一任务；视频无填充回退文字广告通道。
//
import Foundation

enum QMShim {
    /// 在文档开始时注入：提供 window.__qm 控制对象与自动任务循环。
    static let source: String = """
(function(){
  if(window.__qmInstalled) return; window.__qmInstalled = true;
  var L = function(m){ try{ window.webkit && window.webkit.messageHandlers &&
    window.webkit.messageHandlers.qm && window.webkit.messageHandlers.qm.postMessage(String(m)); }catch(e){} };
  var S = { running:false, speed:1200, mode:'adfirst', round:0, done:0, lastCoin:null };

  // 任务按钮文案（与官方 H5 bundle 一致）
  var LABELS = ['看视频领金币','看广告领金币','看视频得金币','领金币','赚金币'];
  var RE = /看视频|看广告|领金币|赚金币/;

  function clickable(el){
    if(!el) return false;
    var r = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
    return !!r && r.width>0 && r.height>0;
  }
  // 找到第一个"未完成"的任务按钮（DOM 文案判定，服务端 Progress 由页面自身维护）
  function findTaskButton(){
    var all = document.querySelectorAll('button,div,span,a');
    var candidates = [];
    for(var i=0;i<all.length;i++){
      var el = all[i];
      if(!clickable(el)) continue;
      var t = (el.textContent||'').trim();
      if(t.length>0 && t.length<40 && (LABELS.indexOf(t)>=0 || RE.test(t))){
        // 跳过明确已完成/置灰
        var cls = (el.className||'') + ' ' + (el.parentElement&&el.parentElement.className||'');
        if(/disabled|finished|done|gray/i.test(cls)) continue;
        candidates.push({el:el, t:t, y:el.getBoundingClientRect().top});
      }
    }
    // 优先"看视频/看广告"广告任务（CoinPilot: adfirst），其次普通领金币
    candidates.sort(function(a,b){
      var aa = /视频|广告/.test(a.t)?0:1, bb = /视频|广告/.test(b.t)?0:1;
      if(S.mode==='adfirst') return aa-bb || a.y-b.y;
      return bb-aa || a.y-b.y;
    });
    return candidates[0]||null;
  }

  function coinValue(){
    var el = document.querySelector('.coin_item_detail_num, [class*=coin] [class*=num]');
    if(!el) return null;
    var n = parseInt((el.textContent||'').replace(/[^0-9]/g,''),10);
    return isNaN(n)?null:n;
  }

  function tick(){
    try{
      if(!S.running) return;
      S.round++;
      var cv = coinValue();
      if(cv!=null){
        if(S.lastCoin!=null && cv>S.lastCoin){ S.done++; L('[金币] '+S.lastCoin+' -> '+cv+' (+'+(cv-S.lastCoin)+')'); }
        S.lastCoin = cv;
      }
      var b = findTaskButton();
      if(b){
        L('[任务] 点击 ' + b.t);
        b.el.click();
      } else {
        // 广告观看/落地页：关闭按钮尝试
        var closes = document.querySelectorAll('[class*=close],[aria-label*=关闭],.close-btn');
        for(var i=0;i<closes.length;i++){ if(clickable(closes[i])){ closes[i].click(); break; } }
        if(S.round%10===0) L('[等待] 无可执行任务，轮询中…');
      }
      // 触发官方刷新
      try{ if(window.Music&&Music.client&&Music.client.trigger) Music.client.trigger('refreshCoin',{source:'qmmobile'}); }catch(e){}
    }catch(e){ L('[异常] '+String(e)); }
    setTimeout(tick, S.speed);
  }

  window.__qm = {
    start: function(opts){
      opts=opts||{};
      if(opts.speed) S.speed = Math.max(300, opts.speed|0);
      if(opts.mode) S.mode = opts.mode;
      if(S.running) return 'already';
      S.running=true; L('[引擎] 已启动 模式='+S.mode+' 间隔='+S.speed+'ms');
      setTimeout(tick, 800);
      return 'started';
    },
    stop: function(){ S.running=false; L('[引擎] 已停止 共完成 '+S.done+' 次'); return 'stopped'; },
    status: function(){ return JSON.stringify({running:S.running,round:S.round,done:S.done,coin:S.lastCoin,mode:S.mode}); },
    // 手动点击首个任务（供自定义版面板按钮）
    tap: function(){ var b=findTaskButton(); if(b){b.el.click(); return b.t;} return 'none'; },
    // 视频无填充时回退文字广告通道：点击非视频类领金币
    fallbackTextAd: function(){
      var all=document.querySelectorAll('button,div,span,a'), c=null;
      for(var i=0;i<all.length;i++){var el=all[i],t=(el.textContent||'').trim();
        if(clickable(el)&&(t==='领金币'||t==='赚金币')){c=el;break;}}
      if(c){c.click(); L('[回退] 文字广告通道 领金币'); return 'ok';}
      return 'none';
    }
  };
  L('[系统] QM 任务引擎已注入');
})();
"""

    /// 注入到金币中心页面文档末尾：悬浮控制台。
    /// 用户进官方页后仍能启动/停止、领一次、看状态、返回助手面板——解决"点金币中心像跳官方app没用"。
    static let dockSource: String = """
(function(){
  if(window.__qmDockInstalled) return; window.__qmDockInstalled=true;
  if(!/coin_center/i.test(location.href)) return;
  function msg(m){ try{ window.webkit.messageHandlers.qm.postMessage(String(m)); }catch(e){} }
  var box=document.createElement('div');
  box.id='__qm_dock';
  box.style.cssText='position:fixed;z-index:2147483647;right:10px;bottom:76px;font:13px/1.4 -apple-system,sans-serif;color:#fff;text-align:center';
  var ball=document.createElement('div');
  ball.textContent='控';
  ball.style.cssText='width:48px;height:48px;border-radius:50%;background:linear-gradient(135deg,#12b7f5,#7b4dff);box-shadow:0 4px 16px rgba(0,0,0,.35);line-height:48px;font-size:17px;cursor:pointer;user-select:none';
  var panel=document.createElement('div');
  panel.id='__qm_panel';
  panel.style.cssText='display:none;width:196px;margin-bottom:8px;padding:11px;border-radius:14px;background:rgba(20,18,40,.94);backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px);box-shadow:0 4px 18px rgba(0,0,0,.4)';
  var stat=document.createElement('div');
  stat.id='__qm_stat';
  stat.style.cssText='font-size:11px;opacity:.92;margin:0 0 9px;padding-bottom:8px;border-bottom:1px solid rgba(255,255,255,.18)';
  stat.textContent='轮次 0 · 完成 0';
  function mkBtn(txt,fn,bg){ var b=document.createElement('button'); b.textContent=txt; b.style.cssText='display:block;width:100%;margin:5px 0;padding:9px;border:0;border-radius:9px;color:#fff;background:'+(bg||'rgba(255,255,255,.18)')+';font-size:13px;cursor:pointer'; b.onclick=function(e){ e.stopPropagation(); try{fn();}catch(err){msg('[控制台] 异常:'+String(err));} }; return b; }
  panel.appendChild(stat);
  panel.appendChild(mkBtn('启动自动任务',function(){ if(window.__qm){ window.__qm.start({mode:'adfirst'}); ball.textContent='停'; msg('[控制台] 已启动，自动找任务点击'); } },'#ff9a3c'));
  panel.appendChild(mkBtn('停止任务',function(){ if(window.__qm){ window.__qm.stop(); ball.textContent='控'; msg('[控制台] 已停止'); } }));
  panel.appendChild(mkBtn('手动领一次',function(){ var r=window.__qm?window.__qm.tap():'none'; msg('[控制台] 领一次:'+r); },'#12b7f5'));
  panel.appendChild(mkBtn('返回助手面板',function(){ msg('loadLocal'); },'#7b4dff'));
  box.appendChild(panel); box.appendChild(ball);
  ball.onclick=function(e){ e.stopPropagation(); panel.style.display=(panel.style.display==='none'?'block':'none'); };
  (document.body||document.documentElement).appendChild(box);
  setInterval(function(){ try{ var s=window.__qm?JSON.parse(window.__qm.status()):null; if(s) stat.textContent='轮次 '+(s.round||0)+' · 完成 '+(s.done||0)+' · 金币 '+(s.coin!=null?s.coin:'-'); }catch(e){} },1500);
})();
"""
}
