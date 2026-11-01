import { localized } from '../../shared/i18n/Localization';
import { AgentWorkspace } from './AgentProtocol';

/** Compatibility dictionary for finite, application-authored remote protocol messages.
 * Never pass model text, tool output, terminal output, user input or receipt summaries here.
 * Unknown text is returned byte-for-byte. Snapshots and events retain original diagnostics.
 */
export function remoteAuthoredMessage(message: string): string {
  switch (message) {
    case "Plugins support macOS ARM64 and Linux x64 / ARM64 (glibc).": return localized($r('app.string.remote_plugin_supported_platforms'));
    case "Choose a valid workspace mode.": return localized($r('app.string.remote_invalid_workspace_mode'));
    case "The retained Worktree directory is missing. Check its location before switching back.": return localized($r('app.string.remote_retained_worktree_missing'));
    case "The existing conversation history could not be found. Reconnect before retrying.": return localized($r('app.string.remote_worktree_history_missing'));

    case "The recovery request is missing a valid chat position.": return localized($r('app.string.agent_recovery_invalid_request'));
    case "The chat has changed. Refresh it and try again.": return localized($r('app.string.agent_recovery_state_changed'));
    case "The interrupted response could not be located. Refresh the chat.": return localized($r('app.string.agent_recovery_context_missing'));
    case "This chat has no unfinished model request to recover.": return localized($r('app.string.agent_recovery_unavailable'));
    case "此会话没有独立 Worktree": // remote protocol literal
    case "This chat does not have an isolated worktree.": return localized($r('app.string.remote_this_chat_does_not_have_an_isolated_worktree_1'));
    case "此操作不支持编辑消息": // remote protocol literal
    case "This operation does not support editing messages.": return localized($r('app.string.remote_this_operation_does_not_support_editing_messages_2'));
    case "队列方式无效": // remote protocol literal
    case "Invalid message queue mode.": return localized($r('app.string.remote_invalid_message_queue_mode_3'));
    case "插件会话标识无效": // remote protocol literal
    case "Invalid plugin session ID.": return localized($r('app.string.remote_invalid_plugin_session_id_4'));
    case "插件配置无效": // remote protocol literal
    case "Invalid plugin configuration.": return localized($r('app.string.remote_invalid_plugin_configuration_5'));
    case "安装操作标识无效": // remote protocol literal
    case "Invalid installation request ID.": return localized($r('app.string.remote_invalid_installation_request_id_6'));
    case "工具操作标识无效": // remote protocol literal
    case "Invalid tool request ID.": return localized($r('app.string.remote_invalid_tool_request_id_7'));
    case "工具任务标识无效": // remote protocol literal
    case "Invalid tool job ID.": return localized($r('app.string.remote_invalid_tool_job_id_8'));
    case "请使用绝对工作目录": // remote protocol literal
    case "Use an absolute working directory.": return localized($r('app.string.remote_use_an_absolute_working_directory_9'));
    case "任务 ID 无效": // remote protocol literal
    case "Invalid task ID.": return localized($r('app.string.remote_invalid_task_id_10'));
    case "命令包含无效字符": // remote protocol literal
    case "The command contains invalid characters.": return localized($r('app.string.remote_the_command_contains_invalid_characters_11'));
    case "命令超时范围为 1 至 3600 秒": // remote protocol literal
    case "Command timeout must be between 1 and 3600 seconds.": return localized($r('app.string.remote_command_timeout_must_be_between_1_and_3600_seconds_12'));
    case "输出游标或长度无效": // remote protocol literal
    case "Invalid output position or length.": return localized($r('app.string.remote_invalid_output_position_or_length_13'));
    case "标题版本无效": // remote protocol literal
    case "Invalid title version.": return localized($r('app.string.remote_invalid_title_version_14'));
    case "缺少内容标识": // remote protocol literal
    case "Content ID is missing.": return localized($r('app.string.remote_content_id_is_missing_15'));
    case "内容标识无效": // remote protocol literal
    case "Invalid content ID.": return localized($r('app.string.remote_invalid_content_id_16'));
    case "工具内容字段无效": // remote protocol literal
    case "Invalid tool content field.": return localized($r('app.string.remote_invalid_tool_content_field_17'));
    case "图片标识无效": // remote protocol literal
    case "Invalid image ID.": return localized($r('app.string.remote_invalid_image_id_18'));
    case "此内容不是可预览的图片": // remote protocol literal
    case "This content is not a previewable image.": return localized($r('app.string.remote_this_content_is_not_a_previewable_image_19'));
    case "事件游标无效": // remote protocol literal
    case "Invalid event position.": return localized($r('app.string.remote_invalid_event_position_20'));
    case "自动合入设置无效": // remote protocol literal
    case "Invalid automatic merge setting.": return localized($r('app.string.remote_invalid_automatic_merge_setting_21'));
    case "请选择独立 Worktree": // remote protocol literal
    case "Select an isolated worktree.": return localized($r('app.string.remote_select_an_isolated_worktree_22'));
    case "参数无效": // remote protocol literal
    case "Invalid parameters.": return localized($r('app.string.remote_invalid_parameters_23'));
    case "分支必须使用独立的会话目录": // remote protocol literal
    case "A fork requires a separate chat directory.": return localized($r('app.string.remote_a_fork_requires_a_separate_chat_directory_24'));
    case "请选择预览中的项目文件": // remote protocol literal
    case "Select project files from the preview.": return localized($r('app.string.remote_select_project_files_from_the_preview_25'));
    case "忽略规则过长": // remote protocol literal
    case "The ignore rules are too long.": return localized($r('app.string.remote_the_ignore_rules_are_too_long_26'));
    case "远端 Pi 运行依赖尚未安装完整，请重新准备远端组件": // remote protocol literal
    case "Remote Pi dependencies are incomplete. Set up the remote components again.": return localized($r('app.string.remote_remote_pi_dependencies_are_incomplete_set_up_the_remote_components_again_27'));
    case "当前会话仍有运行任务": // remote protocol literal
    case "A task is still running in this chat.": return localized($r('app.string.remote_a_task_is_still_running_in_this_chat_28'));
    case "此会话的执行进程尚未退出": // remote protocol literal
    case "This chat's execution process has not exited yet.": return localized($r('app.string.remote_this_chat_s_execution_process_has_not_exited_yet_29'));
    case "此会话仍在执行或创建分支，请结束后再删除": // remote protocol literal
    case "This chat is running or being forked. Wait for it to finish before deleting it.": return localized($r('app.string.remote_this_chat_is_running_or_being_forked_wait_for_it_to_finish_before_deleti_30'));
    case "请等当前任务结束后再创建分支": // remote protocol literal
    case "Wait for the current task to finish before forking.": return localized($r('app.string.remote_wait_for_the_current_task_to_finish_before_forking_31'));
    case "请等当前回复完成后生成标题": // remote protocol literal
    case "Wait for the current reply to finish before generating a title.": return localized($r('app.string.remote_wait_for_the_current_reply_to_finish_before_generating_a_title_32'));
    case "请先结束当前任务": // remote protocol literal
    case "Finish the current task first.": return localized($r('app.string.remote_finish_the_current_task_first_33'));
    case "目录正在使用，请稍后启用 Git": // remote protocol literal
    case "The directory is in use. Enable Git later.": return localized($r('app.string.remote_the_directory_is_in_use_enable_git_later_34'));
    case "请等待任务结束后再修改工作区": // remote protocol literal
    case "Wait for the task to finish before changing the workspace.": return localized($r('app.string.remote_wait_for_the_task_to_finish_before_changing_the_workspace_35'));
    case "工作区仍在处理中": // remote protocol literal
    case "The workspace is still being processed.": return localized($r('app.string.remote_the_workspace_is_still_being_processed_36'));
    case "会话仍在处理中": // remote protocol literal
    case "The chat is still being processed.": return localized($r('app.string.remote_the_chat_is_still_being_processed_37'));
    case "远端并发任务已满，请稍后重试": // remote protocol literal
    case "The remote task limit has been reached. Try again later.": return localized($r('app.string.remote_the_remote_task_limit_has_been_reached_try_again_later_38'));
    case "远端命令并发已满，请等待后再试": // remote protocol literal
    case "The remote command limit has been reached. Wait and try again.": return localized($r('app.string.remote_the_remote_command_limit_has_been_reached_wait_and_try_again_39'));
    case "标题生成繁忙，请稍后重试": // remote protocol literal
    case "Title generation is busy. Try again later.": return localized($r('app.string.remote_title_generation_is_busy_try_again_later_40'));
    case "只能编辑最后一条用户消息，请刷新后重试": // remote protocol literal
    case "Only the last user message can be edited. Refresh and try again.": return localized($r('app.string.remote_only_the_last_user_message_can_be_edited_refresh_and_try_again_41'));
    case "最后一条消息已变化，请刷新后重试": // remote protocol literal
    case "The last message has changed. Refresh and try again.": return localized($r('app.string.remote_the_last_message_has_changed_refresh_and_try_again_42'));
    case "远端未找到该委派请求；不要自动重复发送": // remote protocol literal
    case "The remote delegation request was not found. Do not resend it automatically.": return localized($r('app.string.remote_the_remote_delegation_request_was_not_found_do_not_resend_it_automatical_43'));
    case "运行任务不存在": // remote protocol literal
    case "The run does not exist.": return localized($r('app.string.remote_the_run_does_not_exist_44'));
    case "文件列表分页位置无效": // remote protocol literal
    case "Invalid file list page position.": return localized($r('app.string.remote_invalid_file_list_page_position_45'));
    case "输出游标超过记录长度": // remote protocol literal
    case "The output position exceeds the recorded length.": return localized($r('app.string.remote_the_output_position_exceeds_the_recorded_length_46'));
    case "会话目录分页位置无效": // remote protocol literal
    case "Invalid chat directory page position.": return localized($r('app.string.remote_invalid_chat_directory_page_position_47'));
    case "不能同时指定多个历史位置": // remote protocol literal
    case "Specify only one history position at a time.": return localized($r('app.string.remote_specify_only_one_history_position_at_a_time_48'));
    case "历史分页数量无效": // remote protocol literal
    case "Invalid history page size.": return localized($r('app.string.remote_invalid_history_page_size_49'));
    case "历史位置已变化，请重新加载": // remote protocol literal
    case "The history position has changed. Reload it.": return localized($r('app.string.remote_the_history_position_has_changed_reload_it_50'));
    case "缩略图不支持分页": // remote protocol literal
    case "Thumbnails do not support pagination.": return localized($r('app.string.remote_thumbnails_do_not_support_pagination_51'));
    case "内容分页位置无效": // remote protocol literal
    case "Invalid content page position.": return localized($r('app.string.remote_invalid_content_page_position_52'));
    case "任务正在整理或合入，暂时不能加入新消息": // remote protocol literal
    case "The task is compacting or merging. New messages cannot be added yet.": return localized($r('app.string.remote_the_task_is_compacting_or_merging_new_messages_cannot_be_added_yet_53'));
    case "运行任务已改变，请刷新": // remote protocol literal
    case "The run has changed. Refresh its state.": return localized($r('app.string.remote_the_run_has_changed_refresh_its_state_54'));
    case "待执行消息已满，请等待或取消部分消息": // remote protocol literal
    case "The message queue is full. Wait or cancel some queued messages.": return localized($r('app.string.remote_the_message_queue_is_full_wait_or_cancel_some_queued_messages_55'));
    case "队列消息不存在": // remote protocol literal
    case "The queued message does not exist.": return localized($r('app.string.remote_the_queued_message_does_not_exist_56'));
    case "独立工作区的历史分支请在新会话中创建，避免两个会话共用同一 Worktree": // remote protocol literal
    case "Fork worktree history into a new chat so that two chats do not share the same worktree.": return localized($r('app.string.remote_fork_worktree_history_into_a_new_chat_so_that_two_chats_do_not_share_the_57'));
    case "目标会话已存在": // remote protocol literal
    case "The destination chat already exists.": return localized($r('app.string.remote_the_destination_chat_already_exists_58'));
    case "此会话已绑定其他目录": // remote protocol literal
    case "This chat is bound to another directory.": return localized($r('app.string.remote_this_chat_is_bound_to_another_directory_59'));
    case "会话所属项目或目录不匹配，未删除": // remote protocol literal
    case "The chat's project or directory does not match. It was not deleted.": return localized($r('app.string.remote_the_chat_s_project_or_directory_does_not_match_it_was_not_deleted_60'));
    case "工作区创建记录与当前目录不一致": // remote protocol literal
    case "The workspace creation record does not match the current directory.": return localized($r('app.string.remote_the_workspace_creation_record_does_not_match_the_current_directory_61'));
    case "只能从已有的用户消息创建分支": // remote protocol literal
    case "Forking requires an existing user message.": return localized($r('app.string.remote_forking_requires_an_existing_user_message_62'));
    case "此文件在所选轮次没有改动": // remote protocol literal
    case "This file has no changes in the selected turn.": return localized($r('app.string.remote_this_file_has_no_changes_in_the_selected_turn_63'));
    case "找不到这个精选插件": // remote protocol literal
    case "This curated plugin could not be found.": return localized($r('app.string.remote_this_curated_plugin_could_not_be_found_64'));
    case "此插件不支持该操作": // remote protocol literal
    case "This plugin does not support the operation.": return localized($r('app.string.remote_this_plugin_does_not_support_the_operation_65'));
    case "配置已更新，请重新读取": // remote protocol literal
    case "The configuration has changed. Load it again.": return localized($r('app.string.remote_the_configuration_has_changed_load_it_again_66'));
    case "安装完成后再修改设置": // remote protocol literal
    case "Wait for installation to finish before changing settings.": return localized($r('app.string.remote_wait_for_installation_to_finish_before_changing_settings_67'));
    case "正在使用此插件的任务结束后再修改设置": // remote protocol literal
    case "Wait for tasks using this plugin to finish before changing settings.": return localized($r('app.string.remote_wait_for_tasks_using_this_plugin_to_finish_before_changing_settings_68'));
    case "已有安装操作，请等待结束": // remote protocol literal
    case "An installation is already in progress. Wait for it to finish.": return localized($r('app.string.remote_an_installation_is_already_in_progress_wait_for_it_to_finish_69'));
    case "此会话的插件调用仍在执行": // remote protocol literal
    case "A plugin call is still running in this chat.": return localized($r('app.string.remote_a_plugin_call_is_still_running_in_this_chat_70'));
    case "请先安装插件": // remote protocol literal
    case "Install the plugin first.": return localized($r('app.string.remote_install_the_plugin_first_71'));
    case "root 无法启用 Chrome 沙箱；请使用普通 SSH 用户，或明确允许无沙箱运行": // remote protocol literal
    case "Chrome cannot use its sandbox as root. Use a regular SSH user or explicitly allow running without a sandbox.": return localized($r('app.string.remote_chrome_cannot_use_its_sandbox_as_root_use_a_regular_ssh_user_or_explicit_72'));
    case "请先安装并启用插件": // remote protocol literal
    case "Install and enable the plugin first.": return localized($r('app.string.remote_install_and_enable_the_plugin_first_73'));
    case "插件正在切换，请稍后查询": // remote protocol literal
    case "The plugin is being switched. Check again shortly.": return localized($r('app.string.remote_the_plugin_is_being_switched_check_again_shortly_74'));
    case "插件会话已进入新的任务，请重新读取": // remote protocol literal
    case "The plugin session has started a new task. Reload its state.": return localized($r('app.string.remote_the_plugin_session_has_started_a_new_task_reload_its_state_75'));
    case "此任务绑定的插件版本已释放，请重新开始任务": // remote protocol literal
    case "The plugin version used by this task has been released. Start the task again.": return localized($r('app.string.remote_the_plugin_version_used_by_this_task_has_been_released_start_the_task_ag_76'));
    case "浏览器会话已满，请等待空闲会话释放": // remote protocol literal
    case "The browser session limit has been reached. Wait for a session to become available.": return localized($r('app.string.remote_the_browser_session_limit_has_been_reached_wait_for_a_session_to_become_77'));
    case "插件不支持此工具": // remote protocol literal
    case "The plugin does not support this tool.": return localized($r('app.string.remote_the_plugin_does_not_support_this_tool_78'));
    case "返回过大，请缩小查询或截图范围；不要重复修改": // remote protocol literal
    case "The result is too large. Narrow the query or screenshot area; do not repeat changes.": return localized($r('app.string.remote_the_result_is_too_large_narrow_the_query_or_screenshot_area_do_not_repea_79'));
    case "操作标识已用于其他请求": // remote protocol literal
    case "This operation ID has already been used for another request.": return localized($r('app.string.remote_this_operation_id_has_already_been_used_for_another_request_80'));
    case "此请求标识已用于不同内容": // remote protocol literal
    case "This request ID has already been used for different content.": return localized($r('app.string.remote_this_request_id_has_already_been_used_for_different_content_81'));
    case "不能读取其他会话的浏览器结果": // remote protocol literal
    case "Browser results from another chat cannot be read.": return localized($r('app.string.remote_browser_results_from_another_chat_cannot_be_read_82'));
    case "执行进程记录损坏，请核对远端进程后恢复": // remote protocol literal
    case "The execution process record is corrupt. Check the remote processes before recovery.": return localized($r('app.string.remote_the_execution_process_record_is_corrupt_check_the_remote_processes_befor_83'));
    case "运行状态不是普通文件": // remote protocol literal
    case "The run state is not a regular file.": return localized($r('app.string.remote_the_run_state_is_not_a_regular_file_84'));
    case "运行状态损坏，未自动重试任务": // remote protocol literal
    case "The run state is corrupt. The task was not retried automatically.": return localized($r('app.string.remote_the_run_state_is_corrupt_the_task_was_not_retried_automatically_85'));
    case "最多添加 10 张图片": // remote protocol literal
    case "Add up to 10 images.": return localized($r('app.string.remote_add_up_to_10_images_86'));
    case "图片路径或格式无效，仅支持 PNG、JPEG、WebP 和 GIF": // remote protocol literal
    case "Invalid image path or format. Supported formats are PNG, JPEG, WebP, and GIF.": return localized($r('app.string.remote_invalid_image_path_or_format_supported_formats_are_png_jpeg_webp_and_gif_87'));
    case "图片必须是普通文件，且每张不超过 20 MiB": // remote protocol literal
    case "Images must be regular files, each no larger than 20 MiB.": return localized($r('app.string.remote_images_must_be_regular_files_each_no_larger_than_20_mib_88'));
    case "图片总大小不能超过 32 MiB": // remote protocol literal
    case "The total image size cannot exceed 32 MiB.": return localized($r('app.string.remote_the_total_image_size_cannot_exceed_32_mib_89'));
    case "图片内容与声明格式不一致，请重新添加": // remote protocol literal
    case "The image content does not match its declared format. Add it again.": return localized($r('app.string.remote_the_image_content_does_not_match_its_declared_format_add_it_again_90'));
    case "图片读取不完整，请重新上传": // remote protocol literal
    case "The image could not be fully read. Upload it again.": return localized($r('app.string.remote_the_image_could_not_be_fully_read_upload_it_again_91'));
    case "图片在读取时发生变化，请重新上传": // remote protocol literal
    case "The image changed while being read. Upload it again.": return localized($r('app.string.remote_the_image_changed_while_being_read_upload_it_again_92'));
    case "无法读取图片，请重新上传后发送": // remote protocol literal
    case "The image could not be read. Upload it again before sending.": return localized($r('app.string.remote_the_image_could_not_be_read_upload_it_again_before_sending_93'));
    case "当前模型不支持图片识别，请切换支持视觉的模型": // remote protocol literal
    case "This model does not support images. Switch to a model with vision support.": return localized($r('app.string.remote_this_model_does_not_support_images_switch_to_a_model_with_vision_support_94'));
    case "远端工作目录不存在或无法访问": // remote protocol literal
    case "The remote working directory does not exist or cannot be accessed.": return localized($r('app.string.remote_the_remote_working_directory_does_not_exist_or_cannot_be_accessed_95'));
    case "远端尚无此任务记录；不要自动重新执行": // remote protocol literal
    case "There is no remote record of this task. Do not run it again automatically.": return localized($r('app.string.remote_there_is_no_remote_record_of_this_task_do_not_run_it_again_automatically_96'));
    case "同一任务 ID 的请求内容不同": // remote protocol literal
    case "Requests with the same task ID contain different content.": return localized($r('app.string.remote_requests_with_the_same_task_id_contain_different_content_97'));
    case "Pi 组件版本不匹配，请重新准备远端组件": // remote protocol literal
    case "The Pi component versions do not match. Set up the remote components again.": return localized($r('app.string.remote_the_pi_component_versions_do_not_match_set_up_the_remote_components_agai_98'));
    case "Pi 组件版本不兼容，请重新安装远端组件": // remote protocol literal
    case "The Pi component versions are incompatible. Reinstall the remote components.": return localized($r('app.string.remote_the_pi_component_versions_are_incompatible_reinstall_the_remote_componen_99'));
    case "Pi 编码工具未完整加载，任务未运行": // remote protocol literal
    case "The Pi coding tools did not fully load. The task was not run.": return localized($r('app.string.remote_the_pi_coding_tools_did_not_fully_load_the_task_was_not_run_100'));
    case "Pi 组件不支持会话分支，请重新准备远端组件": // remote protocol literal
    case "The Pi components do not support chat forks. Set up the remote components again.": return localized($r('app.string.remote_the_pi_components_do_not_support_chat_forks_set_up_the_remote_components_101'));
    case "内置凭据保护未挂载，任务未运行": // remote protocol literal
    case "Built-in credential protection was not attached. The task was not run.": return localized($r('app.string.remote_built_in_credential_protection_was_not_attached_the_task_was_not_run_102'));
    case "内置凭据保护组件未正确加载，任务未运行": // remote protocol literal
    case "Built-in credential protection did not load correctly. The task was not run.": return localized($r('app.string.remote_built_in_credential_protection_did_not_load_correctly_the_task_was_not_r_103'));
    case "内置组件执行失败，任务已停止": // remote protocol literal
    case "A built-in component failed. The task has stopped.": return localized($r('app.string.remote_a_built_in_component_failed_the_task_has_stopped_104'));
    case "模型请求失败，请检查凭据、模型名称或远端网络": // remote protocol literal
    case "The model request failed. Check the credentials, model name, and remote network.": return localized($r('app.string.remote_the_model_request_failed_check_the_credentials_model_name_and_remote_net_105'));
    case "任务已中断": // remote protocol literal
    case "The task was interrupted.": return localized($r('app.string.remote_the_task_was_interrupted_106'));
    case "远端运行状态格式不支持": // remote protocol literal
    case "The remote run state format is not supported.": return localized($r('app.string.remote_the_remote_run_state_format_is_not_supported_107'));
    case "此会话已彻底删除": // remote protocol literal
    case "This chat has been permanently deleted.": return localized($r('app.string.remote_this_chat_has_been_permanently_deleted_108'));
    case "此会话已彻底删除，请新建会话": // remote protocol literal
    case "This chat has been permanently deleted. Create a new chat.": return localized($r('app.string.remote_this_chat_has_been_permanently_deleted_create_a_new_chat_109'));
    case "会话不存在": // remote protocol literal
    case "The chat does not exist.": return localized($r('app.string.remote_the_chat_does_not_exist_110'));
    case "不支持的会话事件": // remote protocol literal
    case "Unsupported chat event.": return localized($r('app.string.remote_unsupported_chat_event_111'));
    case "消息缺少有效的内容块标识": // remote protocol literal
    case "The message is missing a valid content block ID.": return localized($r('app.string.remote_the_message_is_missing_a_valid_content_block_id_112'));
    case "消息缺少内容块或完成状态": // remote protocol literal
    case "The message is missing content blocks or completion status.": return localized($r('app.string.remote_the_message_is_missing_content_blocks_or_completion_status_113'));
    case "工具事件无效": // remote protocol literal
    case "Invalid tool event.": return localized($r('app.string.remote_invalid_tool_event_114'));
    case "不支持的会话事件，原始记录未修改": // remote protocol literal
    case "Unsupported chat event. The original record was not changed.": return localized($r('app.string.remote_unsupported_chat_event_the_original_record_was_not_changed_115'));
    case "Pi 会话文件权限不正确": // remote protocol literal
    case "The Pi session file permissions are incorrect.": return localized($r('app.string.remote_the_pi_session_file_permissions_are_incorrect_116'));
    case "远端数据目录权限不正确": // remote protocol literal
    case "The remote data directory permissions are incorrect.": return localized($r('app.string.remote_the_remote_data_directory_permissions_are_incorrect_117'));
    case "Pi 会话记录损坏，原始文件未修改": // remote protocol literal
    case "The Pi session record is corrupt. The original file was not changed.": return localized($r('app.string.remote_the_pi_session_record_is_corrupt_the_original_file_was_not_changed_118'));
    case "Pi 会话目录或格式不匹配": // remote protocol literal
    case "The Pi session directory or format does not match.": return localized($r('app.string.remote_the_pi_session_directory_or_format_does_not_match_119'));
    case "Pi 会话分支记录不完整": // remote protocol literal
    case "The Pi session fork record is incomplete.": return localized($r('app.string.remote_the_pi_session_fork_record_is_incomplete_120'));
    case "会话目录已变化，请重新加载": // remote protocol literal
    case "The chat directory has changed. Reload it.": return localized($r('app.string.remote_the_chat_directory_has_changed_reload_it_121'));
    case "Pi 会话已变化，请重新加载": // remote protocol literal
    case "The Pi session has changed. Reload it.": return localized($r('app.string.remote_the_pi_session_has_changed_reload_it_122'));
    case "会话已变化，请重新加载": // remote protocol literal
    case "The chat has changed. Reload it.": return localized($r('app.string.remote_the_chat_has_changed_reload_it_123'));
    case "此轮消息不在当前会话分支中": // remote protocol literal
    case "This turn is not in the current chat branch.": return localized($r('app.string.remote_this_turn_is_not_in_the_current_chat_branch_124'));
    case "原生会话中没有这条消息": // remote protocol literal
    case "This message is not in the native session.": return localized($r('app.string.remote_this_message_is_not_in_the_native_session_125'));
    case "缩略图生成失败，请重试": // remote protocol literal
    case "The thumbnail could not be generated. Try again.": return localized($r('app.string.remote_the_thumbnail_could_not_be_generated_try_again_126'));
    case "请输入不含凭据、查询参数或片段的 MCP HTTP 地址": // remote protocol literal
    case "Enter an MCP HTTP address without credentials, query parameters, or a fragment.": return localized($r('app.string.remote_enter_an_mcp_http_address_without_credentials_query_parameters_or_a_frag_127'));
    case "MCP 配置目录须为普通目录": // remote protocol literal
    case "The MCP configuration directory must be a regular directory.": return localized($r('app.string.remote_the_mcp_configuration_directory_must_be_a_regular_directory_128'));
    case "不能通过符号链接编辑 MCP 配置": // remote protocol literal
    case "MCP configuration cannot be edited through a symbolic link.": return localized($r('app.string.remote_mcp_configuration_cannot_be_edited_through_a_symbolic_link_129'));
    case "MCP 配置须为不超过 256 KiB 的独立普通文件": // remote protocol literal
    case "MCP configuration must be a standalone regular file no larger than 256 KiB.": return localized($r('app.string.remote_mcp_configuration_must_be_a_standalone_regular_file_no_larger_than_256_k_130'));
    case "MCP 配置超过 256 KiB": // remote protocol literal
    case "MCP configuration exceeds 256 KiB.": return localized($r('app.string.remote_mcp_configuration_exceeds_256_kib_131'));
    case "远程 mcp.json 格式有误，请先修复文件": // remote protocol literal
    case "The remote mcp.json format is invalid. Fix the file first.": return localized($r('app.string.remote_the_remote_mcp_json_format_is_invalid_fix_the_file_first_132'));
    case "远程 mcp.json 需要 mcpServers 对象": // remote protocol literal
    case "The remote mcp.json requires an mcpServers object.": return localized($r('app.string.remote_the_remote_mcp_json_requires_an_mcpservers_object_133'));
    case "MCP 服务数量超过 64 个": // remote protocol literal
    case "The number of MCP services exceeds 64.": return localized($r('app.string.remote_the_number_of_mcp_services_exceeds_64_134'));
    case "已保存配置过大，无法预览": // remote protocol literal
    case "The saved configuration is too large to preview.": return localized($r('app.string.remote_the_saved_configuration_is_too_large_to_preview_135'));
    case "MCP 配置无效": // remote protocol literal
    case "Invalid MCP configuration.": return localized($r('app.string.remote_invalid_mcp_configuration_136'));
    case "请选择 MCP 连接方式": // remote protocol literal
    case "Select an MCP connection type.": return localized($r('app.string.remote_select_an_mcp_connection_type_137'));
    case "请先在远程修复此服务的配置": // remote protocol literal
    case "Fix this service's configuration on the remote machine first.": return localized($r('app.string.remote_fix_this_service_s_configuration_on_the_remote_machine_first_138'));
    case "已有服务不能切换连接方式，请新建服务": // remote protocol literal
    case "An existing service's connection type cannot be changed. Create a new service.": return localized($r('app.string.remote_an_existing_service_s_connection_type_cannot_be_changed_create_a_new_ser_139'));
    case "启动命令只填写可执行文件，参数单独填写": // remote protocol literal
    case "Enter only the executable in the startup command. Enter arguments separately.": return localized($r('app.string.remote_enter_only_the_executable_in_the_startup_command_enter_arguments_separat_140'));
    case "MCP 配置无效，请检查字段": // remote protocol literal
    case "Invalid MCP configuration. Check the fields.": return localized($r('app.string.remote_invalid_mcp_configuration_check_the_fields_141'));
    case "MCP 配置已变更，请重新读取": // remote protocol literal
    case "MCP configuration has changed. Load it again.": return localized($r('app.string.remote_mcp_configuration_has_changed_load_it_again_142'));
    case "MCP 配置已变更，请重新读取后修改": // remote protocol literal
    case "MCP configuration has changed. Load it again before editing.": return localized($r('app.string.remote_mcp_configuration_has_changed_load_it_again_before_editing_143'));
    case "远程服务名称仅支持字母、数字、下划线和短横线": // remote protocol literal
    case "Remote service names support only letters, numbers, underscores, and hyphens.": return localized($r('app.string.remote_remote_service_names_support_only_letters_numbers_underscores_and_hyphen_144'));
    case "已存在同名 MCP 服务": // remote protocol literal
    case "An MCP service with this name already exists.": return localized($r('app.string.remote_an_mcp_service_with_this_name_already_exists_145'));
    case "最多配置 64 个 MCP 服务": // remote protocol literal
    case "Configure up to 64 MCP services.": return localized($r('app.string.remote_configure_up_to_64_mcp_services_146'));
    case "访问令牌格式无效": // remote protocol literal
    case "Invalid access token format.": return localized($r('app.string.remote_invalid_access_token_format_147'));
    case "此服务包含自定义认证，更换地址前请在远程清理相关认证配置": // remote protocol literal
    case "This service uses custom authentication. Remove that authentication configuration remotely before changing the address.": return localized($r('app.string.remote_this_service_uses_custom_authentication_remove_that_authentication_confi_148'));
    case "更换地址时，请重新填写或清除访问令牌": // remote protocol literal
    case "Re-enter or clear the access token when changing the address.": return localized($r('app.string.remote_re_enter_or_clear_the_access_token_when_changing_the_address_149'));
    case "更换命令或参数时，请重新填写或清除环境变量": // remote protocol literal
    case "Re-enter or clear environment variables when changing the command or arguments.": return localized($r('app.string.remote_re_enter_or_clear_environment_variables_when_changing_the_command_or_arg_150'));
    case "远端组件构建信息无效": // remote protocol literal
    case "Invalid remote component build information.": return localized($r('app.string.remote_invalid_remote_component_build_information_151'));
    case "请选择远端绝对目录": // remote protocol literal
    case "Select an absolute remote directory.": return localized($r('app.string.remote_select_an_absolute_remote_directory_152'));
    case "远端目录不存在或无法访问": // remote protocol literal
    case "The remote directory does not exist or cannot be accessed.": return localized($r('app.string.remote_the_remote_directory_does_not_exist_or_cannot_be_accessed_153'));
    case "任务完成信息不完整，改动已保留": // remote protocol literal
    case "The task completion information is incomplete. Changes have been preserved.": return localized($r('app.string.remote_the_task_completion_information_is_incomplete_changes_have_been_preserve_154'));
    case "此目录正在合入其他会话的改动，请稍后发送": // remote protocol literal
    case "Changes from another chat are being merged into this directory. Send your message later.": return localized($r('app.string.remote_changes_from_another_chat_are_being_merged_into_this_directory_send_your_155'));
    case "工作区正在设置": // remote protocol literal
    case "The workspace is being set up.": return localized($r('app.string.remote_the_workspace_is_being_set_up_156'));
    case "工作区正在合入": // remote protocol literal
    case "The workspace is being merged.": return localized($r('app.string.remote_the_workspace_is_being_merged_157'));
    case "已有消息的会话目录已固定，请在新会话中启用 Worktree": // remote protocol literal
    case "A chat's directory is fixed after it has messages. Enable a worktree in a new chat.": return localized($r('app.string.remote_a_chat_s_directory_is_fixed_after_it_has_messages_enable_a_worktree_in_a_158'));
    case "使用 Worktree 需要先启用 Git": // remote protocol literal
    case "Enable Git before using a worktree.": return localized($r('app.string.remote_enable_git_before_using_a_worktree_159'));
    case "请先建立首次提交，作为 Worktree 的起点": // remote protocol literal
    case "Create an initial commit as the starting point for the worktree.": return localized($r('app.string.remote_create_an_initial_commit_as_the_starting_point_for_the_worktree_160'));
    case "请先选择一个目标分支，再创建 Worktree": // remote protocol literal
    case "Select a target branch before creating a worktree.": return localized($r('app.string.remote_select_a_target_branch_before_creating_a_worktree_161'));
    case "工作区目录已被其他分支占用": // remote protocol literal
    case "Another branch is using the workspace directory.": return localized($r('app.string.remote_another_branch_is_using_the_workspace_directory_162'));
    case "工作目录或目标分支已变化，改动保留在 Worktree": // remote protocol literal
    case "The working directory or target branch has changed. Changes remain in the worktree.": return localized($r('app.string.remote_the_working_directory_or_target_branch_has_changed_changes_remain_in_the_163'));
    case "工作区已不属于原来的仓库": // remote protocol literal
    case "The workspace no longer belongs to its original repository.": return localized($r('app.string.remote_the_workspace_no_longer_belongs_to_its_original_repository_164'));
    case "目标目录开始了新的修改，本次未合入": // remote protocol literal
    case "New changes were made in the target directory. This merge was not applied.": return localized($r('app.string.remote_new_changes_were_made_in_the_target_directory_this_merge_was_not_applied_165'));
    case "目标目录已开始修改，本次未合入": // remote protocol literal
    case "Changes have started in the target directory. This merge was not applied.": return localized($r('app.string.remote_changes_have_started_in_the_target_directory_this_merge_was_not_applied_166'));
    case "目录文件或忽略规则已变化，请刷新后确认": // remote protocol literal
    case "Directory files or ignore rules have changed. Refresh before confirming.": return localized($r('app.string.remote_directory_files_or_ignore_rules_have_changed_refresh_before_confirming_167'));
    case "目录已经属于 Git 仓库，请刷新": // remote protocol literal
    case "The directory already belongs to a Git repository. Refresh its state.": return localized($r('app.string.remote_the_directory_already_belongs_to_a_git_repository_refresh_its_state_168'));
    case "此版本暂不自动合入包含子模块的仓库，改动已保留": // remote protocol literal
    case "This version cannot automatically merge repositories with submodules. Changes have been preserved.": return localized($r('app.string.remote_this_version_cannot_automatically_merge_repositories_with_submodules_cha_169'));
    case "尚有未解决的冲突": // remote protocol literal
    case "There are unresolved conflicts.": return localized($r('app.string.remote_there_are_unresolved_conflicts_170'));
    case "自动修复未通过，改动已保留；可继续说明需求后重试": // remote protocol literal
    case "Automatic repair did not pass. Changes have been preserved; add instructions and try again.": return localized($r('app.string.remote_automatic_repair_did_not_pass_changes_have_been_preserved_add_instructio_171'));
    case "目标目录长时间忙碌，改动已保留；空闲后可继续合入": // remote protocol literal
    case "The target directory has remained busy. Changes have been preserved; continue merging when it is available.": return localized($r('app.string.remote_the_target_directory_has_remained_busy_changes_have_been_preserved_conti_172'));
    case "目标目录暂不可用，改动已保留；处理后可继续合入": // remote protocol literal
    case "The target directory is unavailable. Changes have been preserved; resolve the issue and continue merging.": return localized($r('app.string.remote_the_target_directory_is_unavailable_changes_have_been_preserved_resolve_173'));
    case "没有可以撤销的合入": // remote protocol literal
    case "There is no merge to revert.": return localized($r('app.string.remote_there_is_no_merge_to_revert_174'));
    case "Worktree 中还有新改动，请先处理后再撤销": // remote protocol literal
    case "The worktree has new changes. Handle them before reverting.": return localized($r('app.string.remote_the_worktree_has_new_changes_handle_them_before_reverting_175'));
    case "Worktree 还有未合入的成果，请先处理后再撤销": // remote protocol literal
    case "The worktree has unmerged changes. Handle them before reverting.": return localized($r('app.string.remote_the_worktree_has_unmerged_changes_handle_them_before_reverting_176'));
    case "Worktree 还有未保存的改动，请先合入或保留会话": // remote protocol literal
    case "The worktree has unsaved changes. Merge them or keep the chat.": return localized($r('app.string.remote_the_worktree_has_unsaved_changes_merge_them_or_keep_the_chat_177'));
    case "Worktree 还有未合入的成果，请先处理后再删除": // remote protocol literal
    case "The worktree has unmerged changes. Handle them before deleting it.": return localized($r('app.string.remote_the_worktree_has_unmerged_changes_handle_them_before_deleting_it_178'));
    case "缺少可重复执行的验证命令": // remote protocol literal
    case "A repeatable verification command is missing.": return localized($r('app.string.remote_a_repeatable_verification_command_is_missing_179'));
    case "验证命令修改了待合入文件，请整理生成文件并重新验证": // remote protocol literal
    case "Verification changed files awaiting merge. Handle the generated files and verify again.": return localized($r('app.string.remote_verification_changed_files_awaiting_merge_handle_the_generated_files_and_180'));
    case "目标分支持续更新，改动已保留，请稍后继续合入": // remote protocol literal
    case "The target branch keeps changing. Your changes have been preserved; continue merging later.": return localized($r('app.string.remote_the_target_branch_keeps_changing_your_changes_have_been_preserved_contin_181'));
    case "Radius 模型目录响应过大": // remote protocol literal
    case "The Radius model catalog response is too large.": return localized($r('app.string.remote_the_radius_model_catalog_response_is_too_large_182'));
    case "无法读取 Radius 模型目录，请检查 Key、网关地址和远端网络": // remote protocol literal
    case "The Radius model catalog could not be loaded. Check the key, gateway address, and remote network.": return localized($r('app.string.remote_the_radius_model_catalog_could_not_be_loaded_check_the_key_gateway_addre_183'));
    case "Codex 登录授权不匹配": // remote protocol literal
    case "The Codex login authorization does not match.": return localized($r('app.string.remote_the_codex_login_authorization_does_not_match_184'));
    case "ChatGPT 授权不能发送到其他地址": // remote protocol literal
    case "ChatGPT authorization cannot be sent to a different address.": return localized($r('app.string.remote_chatgpt_authorization_cannot_be_sent_to_a_different_address_185'));
    case "请填写 API Key": // remote protocol literal
    case "Enter an API key.": return localized($r('app.string.remote_enter_an_api_key_186'));
    case "API Key 不能包含换行": // remote protocol literal
    case "An API key cannot contain line breaks.": return localized($r('app.string.remote_an_api_key_cannot_contain_line_breaks_187'));
    case "凭据格式无效，请重新连接模型服务": // remote protocol literal
    case "Invalid credential format. Reconnect the model service.": return localized($r('app.string.remote_invalid_credential_format_reconnect_the_model_service_188'));
    case "OpenAI ChatGPT 授权无效或已过期，请在手机重新登录": // remote protocol literal
    case "OpenAI ChatGPT authorization is invalid or expired. Sign in again on your phone.": return localized($r('app.string.remote_openai_chatgpt_authorization_is_invalid_or_expired_sign_in_again_on_your_189'));
    case "OpenAI ChatGPT 凭据无效": // remote protocol literal
    case "Invalid OpenAI ChatGPT credentials.": return localized($r('app.string.remote_invalid_openai_chatgpt_credentials_190'));
    case "此服务需要 API Key 凭据": // remote protocol literal
    case "This service requires an API key.": return localized($r('app.string.remote_this_service_requires_an_api_key_191'));
    case "Codex 需要有效的登录授权，请重新登录": // remote protocol literal
    case "Codex requires valid login authorization. Sign in again.": return localized($r('app.string.remote_codex_requires_valid_login_authorization_sign_in_again_192'));
    case "Codex 登录信息不完整，请重新登录": // remote protocol literal
    case "Codex login information is incomplete. Sign in again.": return localized($r('app.string.remote_codex_login_information_is_incomplete_sign_in_again_193'));
    case "Codex 登录授权格式无效，请重新登录": // remote protocol literal
    case "Invalid Codex login authorization format. Sign in again.": return localized($r('app.string.remote_invalid_codex_login_authorization_format_sign_in_again_194'));
    case "Codex 登录账号或有效期不匹配，请重新登录": // remote protocol literal
    case "The Codex account or authorization validity does not match. Sign in again.": return localized($r('app.string.remote_the_codex_account_or_authorization_validity_does_not_match_sign_in_again_195'));
    case "Codex 登录授权尚未生效，请稍后重试": // remote protocol literal
    case "Codex login authorization is not active yet. Try again later.": return localized($r('app.string.remote_codex_login_authorization_is_not_active_yet_try_again_later_196'));
    case "当前模型不支持此推理强度，请重新选择": // remote protocol literal
    case "This model does not support the selected reasoning effort. Choose another level.": return localized($r('app.string.remote_this_model_does_not_support_the_selected_reasoning_effort_choose_another_197'));
    case "ChatGPT 登录只支持 Responses API": // remote protocol literal
    case "ChatGPT login supports only the Responses API.": return localized($r('app.string.remote_chatgpt_login_supports_only_the_responses_api_198'));
    case "模型服务地址无效": // remote protocol literal
    case "Invalid model service address.": return localized($r('app.string.remote_invalid_model_service_address_199'));
    case "服务地址不能包含凭据、查询参数或片段": // remote protocol literal
    case "The service address cannot contain credentials, query parameters, or a fragment.": return localized($r('app.string.remote_the_service_address_cannot_contain_credentials_query_parameters_or_a_fra_200'));
    case "请使用 HTTPS；仅本机服务允许 HTTP": // remote protocol literal
    case "Use HTTPS. HTTP is allowed only for local services.": return localized($r('app.string.remote_use_https_http_is_allowed_only_for_local_services_201'));
    case "模型服务配置无效": // remote protocol literal
    case "Invalid model service configuration.": return localized($r('app.string.remote_invalid_model_service_configuration_202'));
    case "此供应商不支持所填配置字段": // remote protocol literal
    case "This provider does not support the entered configuration fields.": return localized($r('app.string.remote_this_provider_does_not_support_the_entered_configuration_fields_203'));
    case "请选择受支持的模型服务": // remote protocol literal
    case "Select a supported model service.": return localized($r('app.string.remote_select_a_supported_model_service_204'));
    case "Codex 登录授权仅支持官方服务地址": // remote protocol literal
    case "Codex login authorization supports only the official service address.": return localized($r('app.string.remote_codex_login_authorization_supports_only_the_official_service_address_205'));
    case "推理强度无效": // remote protocol literal
    case "Invalid reasoning effort.": return localized($r('app.string.remote_invalid_reasoning_effort_206'));
    case "合入已停止": // remote protocol literal
    case "Merging has stopped.": return localized($r('app.string.remote_merging_has_stopped_207'));
    case "远端服务正在更新，请重新连接": // remote protocol literal
    case "The remote service is updating. Reconnect.": return localized($r('app.string.remote_the_remote_service_is_updating_reconnect_208'));
    case "App 与远端协议版本不一致": // remote protocol literal
    case "The app and remote protocol versions do not match.": return localized($r('app.string.remote_the_app_and_remote_protocol_versions_do_not_match_209'));
    case "请先进行协议握手": // remote protocol literal
    case "Complete the protocol handshake first.": return localized($r('app.string.remote_complete_the_protocol_handshake_first_210'));
    case "远端有运行中的任务或插件安装，空闲后再更新": // remote protocol literal
    case "Remote tasks or plugin installations are running. Update when they have finished.": return localized($r('app.string.remote_remote_tasks_or_plugin_installations_are_running_update_when_they_have_f_211'));
    case "远端不支持此操作": // remote protocol literal
    case "The remote service does not support this operation.": return localized($r('app.string.remote_the_remote_service_does_not_support_this_operation_212'));
    case "插件不支持此操作": // remote protocol literal
    case "The plugin does not support this operation.": return localized($r('app.string.remote_the_plugin_does_not_support_this_operation_213'));
    case "原会话的 Pi 历史尚不可用": // remote protocol literal
    case "The source chat's Pi history is not available yet.": return localized($r('app.string.remote_the_source_chat_s_pi_history_is_not_available_yet_214'));
    case "原会话历史不完整，无法安全创建分支": // remote protocol literal
    case "The source chat history is incomplete. A fork cannot be created safely.": return localized($r('app.string.remote_the_source_chat_history_is_incomplete_a_fork_cannot_be_created_safely_215'));
    case "原会话历史版本不兼容，无法创建分支": // remote protocol literal
    case "The source chat history version is incompatible. A fork cannot be created.": return localized($r('app.string.remote_the_source_chat_history_version_is_incompatible_a_fork_cannot_be_created_216'));
    case "这条消息不在当前 Pi 会话历史中，无法创建分支": // remote protocol literal
    case "This message is not in the current Pi session history. A fork cannot be created.": return localized($r('app.string.remote_this_message_is_not_in_the_current_pi_session_history_a_fork_cannot_be_c_217'));
    case "目标会话已包含 Pi 历史": // remote protocol literal
    case "The destination chat already contains Pi history.": return localized($r('app.string.remote_the_destination_chat_already_contains_pi_history_218'));
    case "Codex 登录已过期，请在手机刷新授权后重试": // remote protocol literal
    case "Codex login has expired. Refresh authorization on your phone and try again.": return localized($r('app.string.remote_codex_login_has_expired_refresh_authorization_on_your_phone_and_try_agai_219'));
    case "无法访问模型服务，请检查地址和远端网络": // remote protocol literal
    case "The model service cannot be reached. Check its address and the remote network.": return localized($r('app.string.remote_the_model_service_cannot_be_reached_check_its_address_and_the_remote_net_220'));
    case "模型服务拒绝了此凭据，请检查 Key 与账号权限": // remote protocol literal
    case "The model service rejected these credentials. Check the key and account permissions.": return localized($r('app.string.remote_the_model_service_rejected_these_credentials_check_the_key_and_account_p_221'));
    case "此服务没有可用的模型列表接口，尚未验证凭据": // remote protocol literal
    case "This service has no available model list endpoint. Credentials have not been verified.": return localized($r('app.string.remote_this_service_has_no_available_model_list_endpoint_credentials_have_not_b_222'));
    case "模型列表响应过大": // remote protocol literal
    case "The model list response is too large.": return localized($r('app.string.remote_the_model_list_response_is_too_large_223'));
    case "模型服务返回了无法识别的模型列表": // remote protocol literal
    case "The model service returned an unrecognized model list.": return localized($r('app.string.remote_the_model_service_returned_an_unrecognized_model_list_224'));
    case "模型服务没有返回标准模型列表": // remote protocol literal
    case "The model service did not return a standard model list.": return localized($r('app.string.remote_the_model_service_did_not_return_a_standard_model_list_225'));
    case "忽略规则必须是普通文件": // remote protocol literal
    case "The ignore rules must be a regular file.": return localized($r('app.string.remote_the_ignore_rules_must_be_a_regular_file_226'));
    case "待纳入文件超过 1000 个，请先补充忽略规则": // remote protocol literal
    case "More than 1000 files would be included. Add ignore rules first.": return localized($r('app.string.remote_more_than_1000_files_would_be_included_add_ignore_rules_first_227'));
    case "请先排除嵌套仓库目录": // remote protocol literal
    case "Exclude nested repository directories first.": return localized($r('app.string.remote_exclude_nested_repository_directories_first_228'));
    case "协议消息不是有效 JSON": // remote protocol literal
    case "The protocol message is not valid JSON.": return localized($r('app.string.remote_the_protocol_message_is_not_valid_json_229'));
    case "协议消息超过大小限制": // remote protocol literal
    case "The protocol message exceeds the size limit.": return localized($r('app.string.remote_the_protocol_message_exceeds_the_size_limit_230'));
    case "Pi 运行组件未完整安装或版本不兼容，请重新准备远端组件": // remote protocol literal
    case "Pi runtime components are incomplete or incompatible. Set up the remote components again.": return localized($r('app.string.remote_pi_runtime_components_are_incomplete_or_incompatible_set_up_the_remote_c_231'));
    case "参数须为 JSON 字符串数组": // remote protocol literal
    case "Arguments must be a JSON array of strings.": return localized($r('app.string.remote_arguments_must_be_a_json_array_of_strings_232'));
    case "环境变量须为 JSON 字符串对象": // remote protocol literal
    case "Environment variables must be a JSON object with string values.": return localized($r('app.string.remote_environment_variables_must_be_a_json_object_with_string_values_233'));
    case "Radius 没有返回可用模型，请检查账号权限": // remote protocol literal
    case "Radius returned no available models. Check your account permissions.": return localized($r('app.string.remote_radius_returned_no_available_models_check_your_account_permissions_234'));
    case "当前 Pi 内置目录中没有此模型，请选择推荐模型或检查模型名称": // remote protocol literal
    case "This model is not in the built-in Pi catalog. Select a recommended model or check the model name.": return localized($r('app.string.remote_this_model_is_not_in_the_built_in_pi_catalog_select_a_recommended_model_235'));
    case "目录已经由 Git 管理": // remote protocol literal
    case "The directory is already managed by Git.": return localized($r('app.string.remote_the_directory_is_already_managed_by_git_236'));
    case "请先在现有仓库中建立首次提交": // remote protocol literal
    case "Create an initial commit in the existing repository first.": return localized($r('app.string.remote_create_an_initial_commit_in_the_existing_repository_first_237'));
    case "本次远端任务使用的 Codex 凭据已过期，请从手机重新发起，App 会尝试自动续期": // remote protocol literal
    case "The Codex credentials for this remote task have expired. Start it again from your phone; the app will try to renew them.": return localized($r('app.string.remote_the_codex_credentials_for_this_remote_task_have_expired_start_it_again_f_238'));
    case "Codex 登录凭据被拒绝（HTTP 401），请在手机重新登录后再试": // remote protocol literal
    case "Codex login credentials were rejected (HTTP 401). Sign in again on your phone and retry.": return localized($r('app.string.remote_codex_login_credentials_were_rejected_http_401_sign_in_again_on_your_pho_239'));
    case "Codex 拒绝访问（HTTP 403），请检查账号权限、地区与代理节点": // remote protocol literal
    case "Codex denied access (HTTP 403). Check account permissions, region, and proxy server.": return localized($r('app.string.remote_codex_denied_access_http_403_check_account_permissions_region_and_proxy_240'));
    case "Codex 触发限流或账号用量上限，请稍后重试或检查 ChatGPT 用量": // remote protocol literal
    case "Codex reached a rate or account usage limit. Try again later or check ChatGPT usage.": return localized($r('app.string.remote_codex_reached_a_rate_or_account_usage_limit_try_again_later_or_check_cha_241'));
    case "Codex 上下文超过限制，请压缩上下文或新建会话后继续": // remote protocol literal
    case "The Codex context limit was exceeded. Compact the context or start a new chat.": return localized($r('app.string.remote_the_codex_context_limit_was_exceeded_compact_the_context_or_start_a_new_242'));
    case "Codex 网络连接中断或超时，请检查远端代理后重试": // remote protocol literal
    case "The Codex connection was interrupted or timed out. Check the remote proxy and retry.": return localized($r('app.string.remote_the_codex_connection_was_interrupted_or_timed_out_check_the_remote_proxy_243'));
    case "Codex 请求失败，原因未能确认；请稍后重试": // remote protocol literal
    case "The Codex request failed for an unconfirmed reason. Try again later.": return localized($r('app.string.remote_the_codex_request_failed_for_an_unconfirmed_reason_try_again_later_244'));
    case "Agent 请求失败，请检查模型配置与远端网络": // remote protocol literal
    case "The agent request failed. Check model settings and the remote network.": return localized($r('app.string.remote_the_agent_request_failed_check_model_settings_and_the_remote_network_245'));
    case "正在整理上下文": // remote protocol literal
    case "Compacting context\u2026": return localized($r('app.string.remote_compacting_context_246'));
    case "正在自动整理上下文": // remote protocol literal
    case "Automatically compacting context\u2026": return localized($r('app.string.remote_automatically_compacting_context_247'));
    case "上下文整理失败": // remote protocol literal
    case "Context compaction failed.": return localized($r('app.string.remote_context_compaction_failed_248'));
    case "已取消上下文整理": // remote protocol literal
    case "Context compaction was cancelled.": return localized($r('app.string.remote_context_compaction_was_cancelled_249'));
    case "上下文已整理": // remote protocol literal
    case "Context compacted.": return localized($r('app.string.remote_context_compacted_250'));
    case "模型请求暂未成功，正在重试": // remote protocol literal
    case "The model request has not succeeded yet. Retrying\u2026": return localized($r('app.string.remote_the_model_request_has_not_succeeded_yet_retrying_251'));
    case "已恢复响应": // remote protocol literal
    case "Responses have resumed.": return localized($r('app.string.remote_responses_have_resumed_252'));
    case "重试已结束": // remote protocol literal
    case "Retrying has ended.": return localized($r('app.string.remote_retrying_has_ended_253'));
    case "独立工作区已就绪": // remote protocol literal
    case "The isolated workspace is ready.": return localized($r('app.string.remote_the_isolated_workspace_is_ready_254'));
    case "运行已中断，改动保留在 Worktree，继续处理后再合入": // remote protocol literal
    case "The run was interrupted. Changes remain in the worktree; continue working before merging.": return localized($r('app.string.remote_the_run_was_interrupted_changes_remain_in_the_worktree_continue_working_255'));
    case "正在修复冲突或验证问题": // remote protocol literal
    case "Repairing conflicts or verification issues\u2026": return localized($r('app.string.remote_repairing_conflicts_or_verification_issues_256'));
    case "工作区成果已合入": // remote protocol literal
    case "Workspace changes have been merged.": return localized($r('app.string.remote_workspace_changes_have_been_merged_257'));
    case "任务尚未确认完成，改动已保留": // remote protocol literal
    case "Task completion has not been confirmed. Changes have been preserved.": return localized($r('app.string.remote_task_completion_has_not_been_confirmed_changes_have_been_preserved_258'));
    case "改动已完成，等待审核后合入": // remote protocol literal
    case "Changes are complete and awaiting review before merging.": return localized($r('app.string.remote_changes_are_complete_and_awaiting_review_before_merging_259'));
    case "目标目录有未提交修改，保存后将自动继续": // remote protocol literal
    case "The target directory has uncommitted changes. Merging will resume automatically after they are saved.": return localized($r('app.string.remote_the_target_directory_has_uncommitted_changes_merging_will_resume_automat_260'));
    case "等待目标目录的任务结束": // remote protocol literal
    case "Waiting for tasks in the target directory to finish\u2026": return localized($r('app.string.remote_waiting_for_tasks_in_the_target_directory_to_finish_261'));
    case "正在验证合入结果": // remote protocol literal
    case "Verifying the merge result\u2026": return localized($r('app.string.remote_verifying_the_merge_result_262'));
    case "正在重新验证": // remote protocol literal
    case "Verifying again\u2026": return localized($r('app.string.remote_verifying_again_263'));
    case "已撤销上次合入": // remote protocol literal
    case "The previous merge has been reverted.": return localized($r('app.string.remote_the_previous_merge_has_been_reverted_264'));
    case "已停止合入，改动保留在 Worktree": // remote protocol literal
    case "Merging has stopped. Changes remain in the worktree.": return localized($r('app.string.remote_merging_has_stopped_changes_remain_in_the_worktree_265'));
    case "合入未完成，改动保留在 Worktree，请继续处理": // remote protocol literal
    case "Merging is incomplete. Changes remain in the worktree; continue working on them.": return localized($r('app.string.remote_merging_is_incomplete_changes_remain_in_the_worktree_continue_working_on_266'));
    case "正在准备插件": // remote protocol literal
    case "Preparing the plugin\u2026": return localized($r('app.string.remote_preparing_the_plugin_267'));
    case "正在安装依赖": // remote protocol literal
    case "Installing dependencies\u2026": return localized($r('app.string.remote_installing_dependencies_268'));
    case "正在检查启动": // remote protocol literal
    case "Checking startup\u2026": return localized($r('app.string.remote_checking_startup_269'));
    case "正在启用插件": // remote protocol literal
    case "Enabling the plugin\u2026": return localized($r('app.string.remote_enabling_the_plugin_270'));
    case "上次操作被中断，请核对后重试": // remote protocol literal
    case "The previous operation was interrupted. Check its state before retrying.": return localized($r('app.string.remote_the_previous_operation_was_interrupted_check_its_state_before_retrying_271'));
    case "等待浏览器任务结束": // remote protocol literal
    case "Waiting for browser tasks to finish\u2026": return localized($r('app.string.remote_waiting_for_browser_tasks_to_finish_272'));
    case "执行结果未确认，请先核对浏览器状态，不要重复修改": // remote protocol literal
    case "The execution result is unconfirmed. Check the browser state before repeating changes.": return localized($r('app.string.remote_the_execution_result_is_unconfirmed_check_the_browser_state_before_repea_273'));
    case "上次执行结果未确认，先核对状态": // remote protocol literal
    case "The previous execution result is unconfirmed. Check its state first.": return localized($r('app.string.remote_the_previous_execution_result_is_unconfirmed_check_its_state_first_274'));
    case "命令 无效": // remote protocol literal
    case "Invalid command.": return localized($r('app.string.remote_invalid_command_275'));
    case "来源会话 无效": // remote protocol literal
    case "Invalid source chat.": return localized($r('app.string.remote_invalid_source_chat_276'));
    case "请求标识 无效": // remote protocol literal
    case "Invalid request ID.": return localized($r('app.string.remote_invalid_request_id_277'));
    case "方法 无效": // remote protocol literal
    case "Invalid method.": return localized($r('app.string.remote_invalid_method_278'));
    case "模型名称 无效": // remote protocol literal
    case "Invalid model name.": return localized($r('app.string.remote_invalid_model_name_279'));
    case "API Key 无效": // remote protocol literal
    case "Invalid API key.": return localized($r('app.string.remote_invalid_api_key_280'));
    case "目录 无效": // remote protocol literal
    case "Invalid directory.": return localized($r('app.string.remote_invalid_directory_281'));
    case "会话名称 无效": // remote protocol literal
    case "Invalid chat name.": return localized($r('app.string.remote_invalid_chat_name_282'));
    case "项目标识 无效": // remote protocol literal
    case "Invalid project ID.": return localized($r('app.string.remote_invalid_project_id_283'));
    case "MCP 地址 无效": // remote protocol literal
    case "Invalid MCP address.": return localized($r('app.string.remote_invalid_mcp_address_284'));
    case "名称 无效": // remote protocol literal
    case "Invalid name.": return localized($r('app.string.remote_invalid_name_285'));
    case "启动命令 无效": // remote protocol literal
    case "Invalid startup command.": return localized($r('app.string.remote_invalid_startup_command_286'));
    case "整理要求 无效": // remote protocol literal
    case "Invalid compaction instructions.": return localized($r('app.string.remote_invalid_compaction_instructions_287'));
    case "编辑消息位置 无效": // remote protocol literal
    case "Invalid message edit position.": return localized($r('app.string.remote_invalid_message_edit_position_288'));
    case "消息 无效": // remote protocol literal
    case "Invalid message.": return localized($r('app.string.remote_invalid_message_289'));
    case "运行标识 无效": // remote protocol literal
    case "Invalid run ID.": return localized($r('app.string.remote_invalid_run_id_290'));
    case "消息标识 无效": // remote protocol literal
    case "Invalid message ID.": return localized($r('app.string.remote_invalid_message_id_291'));
    case "sessionId 无效": // remote protocol literal
    case "Invalid session ID.": return localized($r('app.string.remote_invalid_session_id_292'));
    case "Pi message id 无效": // remote protocol literal
    case "Invalid Pi message ID.": return localized($r('app.string.remote_invalid_pi_message_id_293'));
    case "Pi turn id 无效": // remote protocol literal
    case "Invalid Pi turn ID.": return localized($r('app.string.remote_invalid_pi_turn_id_294'));
    case "旧版 state.json 尚未迁移到 SQLite；请先运行一次性迁移脚本": // remote protocol literal
    case "The legacy state.json has not been migrated to SQLite. Run the one-time migration script first.": return localized($r('app.string.remote_control_migration_required'));
    case "远端控制面数据库版本不支持": // remote protocol literal
    case "The remote control database version is not supported.": return localized($r('app.string.remote_control_version_unsupported'));
    case "无法保存执行进程记录，任务未开始": // remote protocol literal
    case "The execution process record could not be saved. The task has not started.": return localized($r('app.string.remote_control_worker_save_failed'));
    case "无法清除执行进程记录": // remote protocol literal
    case "The execution process record could not be cleared.": return localized($r('app.string.remote_control_worker_clear_failed'));
    case "远端控制面数据库损坏，未自动重试任务": // remote protocol literal
    case "The remote control database is corrupt. The task was not retried automatically.": return localized($r('app.string.remote_control_database_corrupt'));
    case "远端控制面写入失败，未自动重试任务": // remote protocol literal
    case "Writing the remote control state failed. The task was not retried automatically.": return localized($r('app.string.remote_control_write_failed'));
    case "远端会话目录缺失，未自动重试任务": // remote protocol literal
    case "The remote session directory is missing. The task was not retried automatically.": return localized($r('app.string.remote_session_directory_missing'));
    default: return message;
  }
}

/** Error codes gate template matching; unrecognized external errors remain untouched. */
export function remoteErrorMessage(code: string, message: string): string {
  if (![
    "AGENT_ERROR", "AUTH_FAILED", "BROWSER_ROOT_SANDBOX", "CAPACITY_EXCEEDED", "CHANGE_NOT_FOUND",
    "CONTROL_MIGRATION_REQUIRED", "STATE_WRITE_FAILED", "CONTEXT_LIMIT", "CREDENTIAL_EXPIRED", "DIRECTORY_NOT_FOUND", "EDIT_CONFLICT", "FORK_HISTORY_INVALID",
    "FORK_MESSAGE_UNAVAILABLE", "FORK_SOURCE_UNAVAILABLE", "FORK_TARGET_EXISTS", "FORK_UNAVAILABLE", "FRAME_TOO_LARGE",
    "HANDSHAKE_REQUIRED", "HISTORY_CHANGED", "HISTORY_INVALID", "IMAGE_MODEL_UNSUPPORTED", "IMAGE_PREVIEW_FAILED",
    "INVALID_ARGUMENT", "INVALID_CREDENTIAL", "INVALID_CURSOR", "INVALID_DIRECTORY", "INVALID_EVENT",
    "INVALID_IMAGES", "INVALID_JSON", "INVALID_MCP_CONFIG", "INVALID_MCP_NAME", "INVALID_MCP_TOKEN",
    "INVALID_MCP_URL", "INVALID_MODEL", "JOB_CONFLICT", "JOB_FORBIDDEN", "JOB_NOT_FOUND",
    "MCP_AUTH_BOUND", "MCP_CONFIG_PATH", "MCP_ENV_BOUND", "MCP_LIMIT", "MCP_NAME_CONFLICT",
    "MCP_REVISION_CONFLICT", "MESSAGE_NOT_FOUND", "METHOD_NOT_FOUND", "MODEL_CATALOG_UNAVAILABLE", "MODEL_NOT_FOUND",
    "NETWORK_ERROR", "PLUGIN_BUSY", "PLUGIN_CAPACITY", "PLUGIN_DISABLED", "PLUGIN_EXECUTION_FAILED",
    "PLUGIN_INIT_FAILED", "PLUGIN_NOT_FOUND", "PLUGIN_NOT_INSTALLED", "PLUGIN_RESULT_TOO_LARGE", "PLUGIN_SESSION_CHANGED",
    "PLUGIN_UPDATING", "PLUGIN_VERSION_UNAVAILABLE", "PROTOCOL_MISMATCH", "PROVIDER_ERROR", "PROVIDER_FORBIDDEN",
    "PROVIDER_RATE_LIMIT", "PROVIDER_UNAVAILABLE", "QUEUE_LIMIT", "QUEUE_NOT_FOUND", "REMOTE_ERROR",
    "REQUEST_CONFLICT", "REVISION_CONFLICT", "RUNTIME_IDENTITY", "RUN_ABORTED", "RUN_ACTIVE",
    "RUN_CONFLICT", "RUN_NOT_FOUND", "SDK_INCOMPATIBLE", "SDK_MISSING", "SERVER_STOPPING",
    "SESSION_CONFLICT", "SESSION_DELETED", "SESSION_NOT_FOUND", "STATE_CORRUPT", "STATE_VERSION",
    "TOOL_NOT_FOUND", "TURN_NOT_FOUND", "UNSAFE_DATA_DIRECTORY", "UNSUPPORTED_VALIDATION", "UPGRADE_BUSY",
    "WORKSPACE_BUSY", "WORKSPACE_CHANGED", "WORKSPACE_CHECK_CHANGED_FILES", "WORKSPACE_CONFLICT", "WORKSPACE_DIRTY",
    "WORKSPACE_FORK", "WORKSPACE_GIT_EXISTS", "WORKSPACE_HAS_HISTORY", "WORKSPACE_IGNORE", "WORKSPACE_INTEGRATING",
    "WORKSPACE_MISSING", "WORKSPACE_NEEDS_BRANCH", "WORKSPACE_NEEDS_COMMIT", "WORKSPACE_NEEDS_GIT", "WORKSPACE_NEEDS_INPUT",
    "WORKSPACE_NESTED_REPO", "WORKSPACE_RECEIPT", "WORKSPACE_REPAIR_LIMIT", "WORKSPACE_REVERT", "WORKSPACE_STOPPED",
    "WORKSPACE_SUBMODULE", "WORKSPACE_TARGET_MOVING", "WORKSPACE_TOO_LARGE", "WORKSPACE_UNMERGED", "WORKSPACE_VERIFICATION",
    "WORKSPACE_WAIT",
  ].includes(code)) return message;
  const known = remoteAuthoredMessage(message);
  if (known !== message) return known;
  // Only the exact runtime-authored HTTP templates accept a numeric parameter.
  if (code === 'NETWORK_ERROR') {
    const match = /^模型服务暂时无法验证凭据（HTTP ([0-9]{3})）$/.exec(message); // remote protocol literal
    if (match) return localized($r('app.string.remote_http_validation'), match[1]);
  }
  if (code === 'PROVIDER_UNAVAILABLE') {
    const match = /^Codex 服务暂时不可用（HTTP ([0-9]{3})），请稍后重试$/.exec(message); // remote protocol literal
    if (match) return localized($r('app.string.remote_http_unavailable'), match[1]);
  }
  if (code === 'PROVIDER_ERROR') {
    const match = /^Codex 请求失败（HTTP ([0-9]{3})），原因未能确认；请稍后重试$/.exec(message); // remote protocol literal
    if (match) return localized($r('app.string.remote_http_failed'), match[1]);
  }
  return message;
}

/** Branch names are protocol fields, never extracted by a broad text replacement. */
export function remoteWorkspaceMessage(workspace: AgentWorkspace): string {
  const message = workspace.message, branch = workspace.targetBranch;
  if (workspace.state === 'merged' && (message === '改动已合入 ' + branch || message === '已合入 ' + branch)) // remote protocol literal
    return localized($r('app.string.remote_branch_merged'), branch);
  if (workspace.state === 'queued' && message === '等待合入 ' + branch) // remote protocol literal
    return localized($r('app.string.remote_branch_waiting'), branch);
  if (workspace.state === 'merging' && message === '正在合入 ' + branch) // remote protocol literal
    return localized($r('app.string.remote_branch_merging'), branch);
  if (workspace.state === 'merged' && message === '工作区与 ' + branch + ' 一致，没有需要合入的新改动') // remote protocol literal
    return localized($r('app.string.remote_branch_same'), branch);
  return remoteAuthoredMessage(message);
}
