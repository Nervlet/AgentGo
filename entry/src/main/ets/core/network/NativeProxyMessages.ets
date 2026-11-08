import { localized } from '../../shared/i18n/Localization';

/** Only app-owned native codes are translated; external messages remain unchanged. */
export function nativeProxyMessage(message: string): string {
  switch (message) {
    case 'AGENTGO_PROXY_DNS_UNAVAILABLE': return localized($r('app.string.settings_network_dns_unavailable'));
    case 'AGENTGO_PROXY_SUBSCRIPTION_FORMAT': return localized($r('app.string.settings_subscription_format_invalid'));
    case 'AGENTGO_PROXY_SUBSCRIPTION_ENCRYPTED': return localized($r('app.string.settings_subscription_encrypted_unsupported'));
    case 'AGENTGO_PROXY_CORE_RESPONSE': return localized($r('app.string.settings_native_proxy_core_response'));
    case 'AGENTGO_PROXY_TASK_INCOMPLETE': return localized($r('app.string.settings_native_proxy_task_incomplete'));
    case 'AGENTGO_PROXY_INVALID_ARGUMENT': return localized($r('app.string.settings_native_proxy_invalid_argument'));
    case 'AGENTGO_PROXY_TASK_START_FAILED': return localized($r('app.string.settings_native_proxy_task_start_failed'));
    case 'AGENTGO_PROXY_CA_PATH_UNAVAILABLE': return localized($r('app.string.settings_native_proxy_ca_path_unavailable'));
    case 'AGENTGO_PROXY_CA_PATH_INVALID': return localized($r('app.string.settings_native_proxy_ca_path_invalid'));
    case 'AGENTGO_PROXY_CA_READ_FAILED': return localized($r('app.string.settings_native_proxy_ca_read_failed'));
    case 'AGENTGO_PROXY_CA_EMPTY': return localized($r('app.string.settings_native_proxy_ca_empty'));
    case 'AGENTGO_PROXY_CA_LOAD_FAILED': return localized($r('app.string.settings_native_proxy_ca_load_failed'));
    case 'AGENTGO_PROXY_CONFIG_CONTENT': return localized($r('app.string.settings_native_proxy_config_content'));
    case 'AGENTGO_PROXY_NODE_COUNT': return localized($r('app.string.settings_native_proxy_node_count'));
    case 'AGENTGO_PROXY_NODE_NAME': return localized($r('app.string.settings_native_proxy_node_name'));
    case 'AGENTGO_PROXY_NODE_TYPE': return localized($r('app.string.settings_native_proxy_node_type'));
    case 'AGENTGO_PROXY_NODE_ADDRESS': return localized($r('app.string.settings_native_proxy_node_address'));
    case 'AGENTGO_PROXY_NODE_EXTENSION': return localized($r('app.string.settings_native_proxy_node_extension'));
    case 'AGENTGO_PROXY_NODE_PARAMETERS': return localized($r('app.string.settings_native_proxy_node_parameters'));
    case 'AGENTGO_PROXY_AUTH_GENERATION': return localized($r('app.string.settings_native_proxy_auth_generation'));
    case 'AGENTGO_PROXY_CONFIG_INVALID': return localized($r('app.string.settings_native_proxy_config_invalid'));
    case 'AGENTGO_PROXY_LISTENER_FAILED': return localized($r('app.string.settings_native_proxy_listener_failed'));
    case 'AGENTGO_PROXY_NODE_MISSING': return localized($r('app.string.settings_native_proxy_node_missing'));
    case 'AGENTGO_PROXY_TEST_URL': return localized($r('app.string.settings_native_proxy_test_url'));
    case 'AGENTGO_PROXY_CORE_CONFIG': return localized($r('app.string.settings_native_proxy_core_config'));
    case 'AGENTGO_PROXY_UNKNOWN_ACTION': return localized($r('app.string.settings_native_proxy_unknown_action'));
    case 'AGENTGO_PROXY_STATUS_ENCODING': return localized($r('app.string.settings_native_proxy_status_encoding'));
    default: return message;
  }
}
