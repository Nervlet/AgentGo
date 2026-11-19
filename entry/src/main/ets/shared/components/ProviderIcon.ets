/** Provider marks bundled locally; sources and licenses are in THIRD_PARTY_NOTICES.md. */
@Component
export struct ProviderIcon {
  @Prop provider: string = '';
  @Prop iconSize: number = 28;
  @Prop compact: boolean = false;
  private source(): Resource {
    switch (this.provider) {
      case 'moonshotai-cn': return $r('app.media.provider_moonshot');
      case 'moonshotai': return $r('app.media.provider_moonshot');
      case 'kimi-coding': return $r('app.media.provider_kimi_color');
      case 'deepseek': return $r('app.media.provider_deepseek_color');
      case 'azure': return $r('app.media.provider_azure_color');
      case 'cerebras': return $r('app.media.provider_cerebras_color');
      case 'mistral': return $r('app.media.provider_mistral_color');
      case 'xiaomi': return $r('app.media.provider_xiaomimimo');
      case 'xiaomi-token-plan-cn': return $r('app.media.provider_xiaomimimo');
      case 'xiaomi-token-plan-ams': return $r('app.media.provider_xiaomimimo');
      case 'xiaomi-token-plan-sgp': return $r('app.media.provider_xiaomimimo');
      case 'minimax-cn': return $r('app.media.provider_minimax_color');
      case 'minimax': return $r('app.media.provider_minimax_color');
      case 'vercel-ai-gateway': return $r('app.media.provider_vercel');
      case 'openrouter': return $r('app.media.provider_openrouter');
      case 'anthropic': return $r('app.media.provider_anthropic');
      case 'groq': return $r('app.media.provider_groq');
      case 'google-vertex': return $r('app.media.provider_vertexai_color');
      case 'cloudflare-ai-gateway': return $r('app.media.provider_cloudflare_color');
      case 'cloudflare-workers-ai': return $r('app.media.provider_cloudflare_color');
      case 'opencode-go': return $r('app.media.provider_opencode');
      case 'opencode': return $r('app.media.provider_opencode');
      case 'openai-codex':
      case 'openai': return $r('app.media.provider_openai');
      case 'xai': return $r('app.media.provider_xai');
      case 'amazon-bedrock': return $r('app.media.provider_bedrock_color');
      case 'google': return $r('app.media.provider_gemini_color');
      case 'together': return $r('app.media.provider_together_color');
      case 'baseten': return $r('app.media.provider_baseten');
      case 'qwen-token-plan-cn': return $r('app.media.provider_bailian_color');
      case 'qwen-token-plan': return $r('app.media.provider_bailian_color');
      case 'qwen-token-plan-individual-cn':
      case 'qwen-token-plan-individual': return $r('app.media.provider_bailian_color');
      case 'zai-coding-cn': return $r('app.media.provider_zhipu_color');
      case 'zai': return $r('app.media.provider_zai');
      case 'nvidia': return $r('app.media.provider_nvidia_color');
      case 'huggingface': return $r('app.media.provider_huggingface_color');
      case 'fireworks': return $r('app.media.provider_fireworks_color');
      case 'ant-ling': return $r('app.media.provider_antling');
      case 'github-copilot': return $r('app.media.provider_githubcopilot');
      case 'radius': return $r('app.media.provider_radius');
      default: return $r('app.media.provider_openai');
    }
  }
  private monochrome(): boolean { return this.provider === 'moonshotai-cn' || this.provider === 'xiaomi' || this.provider === 'xiaomi-token-plan-cn' || this.provider === 'ant-ling' || this.provider === 'anthropic' || this.provider === 'baseten' || this.provider === 'github-copilot' || this.provider === 'groq' || this.provider === 'moonshotai' || this.provider === 'openai' || this.provider === 'openai-codex' || this.provider === 'opencode-go' || this.provider === 'opencode' || this.provider === 'openrouter' || this.provider === 'radius' || this.provider === 'vercel-ai-gateway' || this.provider === 'xai' || this.provider === 'xiaomi-token-plan-ams' || this.provider === 'xiaomi-token-plan-sgp' || this.provider === 'zai'; }
  build() {
    Stack() {
      if (this.monochrome()) {
        Image(this.source()).width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain)
          .fillColor($r('app.color.text_primary')).draggable(false).accessibilityLevel('no')
      } else {
        Image(this.source()).width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain)
          .draggable(false).accessibilityLevel('no')
      }
    }.width(this.iconSize + (this.compact ? 4 : 12)).height(this.iconSize + (this.compact ? 4 : 12)).borderRadius(this.compact ? 4 : 10)
      .backgroundColor(this.provider === 'kimi-coding' ? '#101114' : this.compact ? Color.Transparent : $r('app.color.raised_background'))
  }
}
