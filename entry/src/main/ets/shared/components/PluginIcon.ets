/** Original Phosphor duotone SVGs; pinned sources and MIT notice are in THIRD_PARTY_NOTICES.md. */
@Component
export struct PluginIcon {
  @Prop pluginId: string = '';
  @Prop iconSize: number = 24;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';

  private source(): Resource {
    switch (this.pluginId) {
      case 'network-proxy': return $r('app.media.plugin_network_proxy');
      case 'session-naming': return $r('app.media.plugin_session_naming');
      default: return $r('app.media.plugin_generic');
    }
  }

  build() {
    Image(this.source()).width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain)
      .fillColor(this.accent).draggable(false).accessibilityLevel('no')
  }
}
