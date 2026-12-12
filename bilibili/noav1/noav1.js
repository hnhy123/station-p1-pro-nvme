(() => {
  const isAV1 = (s) => typeof s === "string" && /av01|av1/i.test(s);
  try {
    const orig = MediaSource.isTypeSupported.bind(MediaSource);
    MediaSource.isTypeSupported = (t) => (isAV1(t) ? false : orig(t));
  } catch (e) {}
  try {
    const origCan = HTMLMediaElement.prototype.canPlayType;
    HTMLMediaElement.prototype.canPlayType = function (t) {
      return isAV1(t) ? "" : origCan.call(this, t);
    };
  } catch (e) {}
  try {
    if (navigator.mediaCapabilities) {
      const origDI = navigator.mediaCapabilities.decodingInfo.bind(navigator.mediaCapabilities);
      navigator.mediaCapabilities.decodingInfo = (cfg) => {
        try { if (isAV1(JSON.stringify(cfg))) return Promise.resolve({supported:false, smooth:false, powerEfficient:false}); } catch (e) {}
        return origDI(cfg);
      };
    }
  } catch (e) {}
})();
