# frozen_string_literal: true

module Slackmine
  # Request-scoped state: Rails resets CurrentAttributes before and after every
  # request and job, so a checked box never leaks into a later request.
  if defined?(ActiveSupport::CurrentAttributes)
    class MuteState < ActiveSupport::CurrentAttributes
      attribute :silenced
    end
  else
    # Standalone test environment without Rails.
    module MuteState
      class << self
        attr_accessor :silenced

        def reset
          self.silenced = nil
        end
      end
    end
  end

  # "Do not notify Slack" checkbox on the Issue new/edit forms. When checked,
  # every Slack channel notification enqueued by that request is skipped:
  # the Issue creation/update, its comment and time logged in the same form.
  module NotificationMute
    PARAM = 'slackmine_silent_notification'

    module_function

    def checkbox_enabled?(project)
      !project.nil? && Slackmine.effective_config(project).dig('slack', 'mute_checkbox') == true
    end

    def checked?(params)
      !params.nil? && params[PARAM].to_s == '1'
    end

    # The setting is checked again on submission, so a crafted parameter has
    # no effect on projects where the checkbox is not offered.
    def apply(params, project)
      MuteState.silenced = true if checked?(params) && checkbox_enabled?(project)
    end

    def silenced?
      MuteState.silenced == true
    end
  end

  if defined?(Redmine::Hook::ViewListener)
    class NotificationMuteHook < Redmine::Hook::ViewListener
      # Edit form: next to the notes, outside the attributes that Redmine
      # re-renders when the status or tracker changes.
      def view_issues_edit_notes_bottom(context = {})
        render_checkbox(context, tabular: false)
      end

      # The new-Issue form has no notes section; the edit form uses the hook above.
      def view_issues_form_details_bottom(context = {})
        issue = context[:issue]
        issue&.new_record? ? render_checkbox(context, tabular: true) : ''
      end

      def controller_issues_new_before_save(context = {})
        NotificationMute.apply(context[:params], context[:issue]&.project)
      end

      def controller_issues_edit_before_save(context = {})
        NotificationMute.apply(context[:params], context[:issue]&.project)
      end

      private

      def render_checkbox(context, tabular:)
        return '' unless NotificationMute.checkbox_enabled?(context[:issue]&.project)

        options = { partial: 'slackmine/silent_notification', locals: { tabular: tabular } }
        view = context[:hook_caller]
        view.respond_to?(:render) ? view.render(options) : context[:controller].send(:render_to_string, options)
      end
    end
  end
end
