# frozen_string_literal: true

require_relative 'image_notification_test'

class ProjectGroupsTest < Minitest::Test
  def project(identifier)
    OpenStruct.new(id: 1, identifier: identifier, name: identifier)
  end

  def settings
    {
      'slack' => { 'attachment_color' => '#111111' },
      'project_groups' => {
        'personal' => { 'projects' => %w[personal-a personal-b], 'events' => false,
                        'slack' => { 'attachment_color' => '#222222', 'compact' => 'group' } },
        'later' => { 'projects' => ['personal-b'], 'slack' => { 'attachment_color' => '#333333' } },
        'broken' => 'not a hash'
      },
      'projects' => {
        'personal-a' => { 'slack' => { 'attachment_color' => '#444444' } },
        'personal-b' => { 'events' => { 'issue' => { 'created' => true } } }
      }
    }
  end

  def test_group_settings_apply_in_file_order_and_project_settings_win
    Slackmine.stub(:config, settings) do
      assert_equal '#444444', Slackmine.effective_config(project('personal-a')).dig('slack', 'attachment_color')
      assert_equal 'group', Slackmine.effective_config(project('personal-a')).dig('slack', 'compact')
      assert_equal '#333333', Slackmine.effective_config(project('personal-b')).dig('slack', 'attachment_color')
      assert_equal '#111111', Slackmine.effective_config(project('other')).dig('slack', 'attachment_color')
      refute Slackmine.project_config(project('personal-a')).key?('projects')
    end
  end

  def test_events_false_mutes_group_members_and_project_events_override_it
    Slackmine.stub(:config, settings) do
      refute Slackmine.event_enabled?(project('personal-a'), 'issue_created')
      refute Slackmine.event_enabled?(project('personal-a'), 'status_changed')
      refute Slackmine.event_enabled?(project('personal-a'), 'wiki_created')
      # personal-b replaces the group's events: false with its own events map.
      assert Slackmine.event_enabled?(project('personal-b'), 'issue_created')
      assert Slackmine.event_enabled?(project('other'), 'issue_created')
    end
  end

  def test_global_events_false_mutes_everything_unless_a_project_enables_an_event
    config = { 'events' => false, 'projects' => { 'loud' => { 'events' => { 'issue' => { 'created' => true } } } } }
    Slackmine.stub(:config, config) do
      refute Slackmine.event_enabled?(project('quiet'), 'issue_created')
      assert Slackmine.event_enabled?(project('loud'), 'issue_created')
      refute Slackmine.event_enabled?(project('loud'), 'wiki_created')
    end
  end

  def test_group_channel_and_due_reminder_days_are_used
    config = { 'slack' => { 'default_channel_id' => 'CDEFAULT' },
               'project_groups' => { 'team' => { 'projects' => ['grouped'],
                                                 'slack' => { 'default_channel_id' => 'CGROUP' },
                                                 'due_reminders' => { 'days' => 10 } } } }
    Slackmine.stub(:config, config) do
      assert_equal 'CGROUP', Slackmine.channel_id(project('grouped'))
      assert_equal 'CDEFAULT', Slackmine.channel_id(project('other'))
      assert_equal 10, Slackmine.due_reminder_max_days
    end
  end
end

class NotificationMuteTest < Minitest::Test
  def teardown
    Slackmine::MuteState.reset
  end

  def project(identifier = 'agentic')
    OpenStruct.new(id: 7, identifier: identifier, name: identifier)
  end

  def param
    { Slackmine::NotificationMute::PARAM => '1' }
  end

  def test_checked_box_silences_only_where_the_checkbox_is_enabled
    Slackmine.stub(:config, { 'slack' => { 'mute_checkbox' => true } }) do
      Slackmine::NotificationMute.apply({}, project)
      refute Slackmine::NotificationMute.silenced?
      Slackmine::NotificationMute.apply({ Slackmine::NotificationMute::PARAM => '0' }, project)
      refute Slackmine::NotificationMute.silenced?
      Slackmine::NotificationMute.apply(param, project)
      assert Slackmine::NotificationMute.silenced?
    end
    Slackmine::MuteState.reset
    Slackmine.stub(:config, {}) do
      Slackmine::NotificationMute.apply(param, project)
      refute Slackmine::NotificationMute.silenced?, 'a crafted parameter must not work when the checkbox is disabled'
      refute Slackmine::NotificationMute.apply(param, nil)
    end
  end

  def test_checkbox_setting_supports_group_and_project_overrides
    config = { 'project_groups' => { 'team' => { 'projects' => %w[on off], 'slack' => { 'mute_checkbox' => true } } },
               'projects' => { 'off' => { 'slack' => { 'mute_checkbox' => false } } } }
    Slackmine.stub(:config, config) do
      assert Slackmine::NotificationMute.checkbox_enabled?(project('on'))
      refute Slackmine::NotificationMute.checkbox_enabled?(project('off'))
      refute Slackmine::NotificationMute.checkbox_enabled?(project('other'))
    end
  end

  def test_silenced_request_enqueues_nothing
    queued = []
    Slackmine.stub(:config, {}) do
      Slackmine::NotificationSafety.stub(:context, ->(*) { { 'event' => 'issue_created' } }) do
        SlackmineNotificationJob.stub(:perform_later, ->(*args) { queued << args }) do
          Slackmine.enqueue({ 'text' => 'one' }, project: project, event: 'issue_created')
          Slackmine::MuteState.silenced = true
          Slackmine.enqueue({ 'text' => 'two' }, project: project, event: 'issue_created')
          Slackmine.enqueue({ 'text' => 'three' }, project: project, event: 'time_entry_created')
        end
      end
    end
    assert_equal ['one'], queued.map { |args| args.first['text'] }
  end
end
