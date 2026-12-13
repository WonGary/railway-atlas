/* Offline assistant document, shared by the iOS reader and the Web/Android chat. */
(function (root) {
  "use strict";
  const md = root.markdownit({html: false, linkify: false, typographer: false, breaks: false});
  const escape = md.utils.escapeHtml;
  const valid = md.validateLink.bind(md);
  md.validateLink = address => {
    const host = /^https?:\/\/([^/?#]+)(?:[/?#]|$)/i.exec(address);
    return !!host && !/[@\\\s]/.test(host[1]) && !/[\u0000-\u0020\\]/.test(address) && valid(address);
  };
  // Chat history must not load an external image, tracking pixel or other remote resource.
  md.renderer.rules.image = (tokens, i) => escape(tokens[i].content || "图片");
  const link = md.renderer.rules.link_open || ((tokens, i, opts, env, self) => self.renderToken(tokens, i, opts));
  md.renderer.rules.link_open = (tokens, i, opts, env, self) => {
    tokens[i].attrSet("target", "_blank");
    tokens[i].attrSet("rel", "noopener noreferrer");
    return link(tokens, i, opts, env, self);
  };
  md.renderer.rules.table_open = () => '<div class="atlas-table-scroll" tabindex="0" aria-label="表格"><table>';
  md.renderer.rules.table_close = () => "</table></div>\n";
  root.AtlasReply = Object.freeze({html: text => md.render(String(text ?? ""))});
})(globalThis);
