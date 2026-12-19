<%@ Control Language="C#" AutoEventWireup="false" CodeBehind="YafForumModule.ascx.cs" Inherits="YAF.MojoPortal.YafForumModule" %>
<link rel="stylesheet" href="<%= this.ResolveUrl("~/YafForum/yaf-mojoportal.css") %>?v=3.2.20" />
<script>
	// YAF.NET uses Bootstrap 5, the mojoPortal skin may use Bootstrap 3 with jQuery plugins (e.g. SmartMenus):
	// Bootstrap 5 must not replace the jQuery plugins of the skin ($.fn.dropdown, $.fn.modal...).
	(function ($) {
		document.body.setAttribute('data-bs-no-jquery', '');

		if (!$ || !$.fn) {
			return;
		}

		// YAF opens its dialogs with $(...).modal('show'): the forum dialogs with Bootstrap 5, the others with the skin
		var skinModal = $.fn.modal;

		function modal(option) {
			var args = arguments;

			return this.each(function () {
				if (window.bootstrap && $(this).closest('.yafnet').length) {
					var instance = window.bootstrap.Modal.getOrCreateInstance(this);

					if (typeof option === 'string') {
						if (typeof instance[option] === 'function') {
							instance[option]();
						}
					} else {
						instance.show();
					}
				} else if (skinModal) {
					skinModal.apply($(this), args);
				}
			});
		}

		Object.defineProperty($.fn, 'modal', {
			configurable: true,
			enumerable: true,
			get: function () { return modal; },
			set: function (value) {
				if (value !== modal) {
					skinModal = value;
				}
			}
		});
	})(window.jQuery);
</script>
<portal:OuterWrapperPanel ID="pnlOuterWrap" runat="server">
	<portal:InnerWrapperPanel ID="pnlInnerWrap" runat="server" CssClass="panelwrapper yafforum">
		<portal:ModuleTitleControl ID="Title1" runat="server" />
		<portal:OuterBodyPanel ID="pnlOuterBody" runat="server">
			<portal:InnerBodyPanel ID="pnlInnerBody" runat="server" CssClass="modulecontent">
				<asp:PlaceHolder ID="phForum" runat="server" />
			</portal:InnerBodyPanel>
		</portal:OuterBodyPanel>
	</portal:InnerWrapperPanel>
</portal:OuterWrapperPanel>
