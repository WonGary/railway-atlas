// This WKWebView renders a texture for MapKit and has no on-screen DOM.
// WebKit suspends requestAnimationFrame for such pages. Only schedule a timer
// when MapLibre requests a frame, and let its normal idle loop stop the clock.
window.requestAnimationFrame = callback => window.setTimeout(() => callback(performance.now()), 20);
window.cancelAnimationFrame = handle => window.clearTimeout(handle);
