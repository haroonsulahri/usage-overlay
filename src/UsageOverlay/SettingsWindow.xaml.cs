using System.Globalization;
using System.IO;
using System.Diagnostics;
using System.ComponentModel;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;
using System.Windows.Navigation;
using CodexUsage.Core.Settings;
using UsageOverlay.Infrastructure;
using UsageOverlay.Services;

namespace UsageOverlay;

public partial class SettingsWindow : Window
{
    private const double NudgeAmount = 20;

    private readonly Func<SettingsSaveRequest, Task<SettingsSaveResult>> _saveSettings;
    private readonly Action _openLogs;
    private readonly bool _startupSupported;
    private bool _hasCursorKey;
    private bool _removeCursorKeyPending;
    private bool _isSaving;
    private OverlaySettings _settings;
    private bool _startAutomatically;
    private DateTimeOffset? _pendingPausedUntil;
    private double _pendingHorizontalOffset;
    private double _pendingVerticalOffset;

    public bool IsHiddenByUser { get; private set; }

    public SettingsWindow(
        OverlaySettings settings,
        bool startAutomatically,
        bool startupSupported,
        ProviderSettingsStatus providerStatus,
        Func<SettingsSaveRequest, Task<SettingsSaveResult>> saveSettings,
        Action openLogs)
    {
        InitializeComponent();
        _settings = settings.Normalize();
        _startAutomatically = startAutomatically;
        _startupSupported = startupSupported;
        _pendingPausedUntil = _settings.PausedUntil;
        _pendingHorizontalOffset = _settings.HorizontalOffset;
        _pendingVerticalOffset = _settings.VerticalOffset;
        _saveSettings = saveSettings;
        _openLogs = openLogs;
        _hasCursorKey = providerStatus.HasCursorKey;
        CodexCliStatusText.Text = providerStatus.Codex;
        CodexAppStatusText.Text = providerStatus.Codex;
        ClaudeStatusText.Text = providerStatus.Claude;
        CursorStatusText.Text = providerStatus.Cursor;
        ClaudeSettingsPathText.Text =
            $"Updates Claude Code’s status line in {providerStatus.ClaudeSettingsPath} after each reply. An existing status line keeps working, and turning this off restores it.";
        LoadControls();
    }

    private void LoadControls()
    {
        StartAutomaticallyCheckBox.IsChecked = _startAutomatically;
        StartAutomaticallyCheckBox.IsEnabled = _startupSupported;
        CodexEnabledCheckBox.IsChecked = _settings.CodexEnabled;
        ClaudeEnabledCheckBox.IsChecked = _settings.ClaudeEnabled;
        ClaudeWeeklyPrimaryCheckBox.IsChecked = _settings.ClaudeWeeklyPrimary;
        ClaudeStatusLineCheckBox.IsChecked = _settings.ClaudeStatusLineEnabled;
        ClaudeAccountUsageCheckBox.IsChecked = _settings.ClaudeAccountUsageEnabled;
        ClaudeAutomaticRenewalCheckBox.IsChecked = _settings.ClaudeAutomaticRenewalEnabled;
        CursorAccountUsageCheckBox.IsChecked = _settings.CursorAccountUsageEnabled;
        CursorEnabledCheckBox.IsChecked = _settings.CursorEnabled;
        CursorEmailTextBox.Text = _settings.CursorAccountEmail;
        CursorKeyPasswordBox.Clear();
        _removeCursorKeyPending = false;
        UpdateCursorControls();
        CodexOnlyVisibilityRadio.IsChecked = _settings.ShowOnlyWhenCodexActive;
        OverlayOnlyOnCodexCheckBox.IsChecked = _settings.OverlayOnlyOnCodex;
        AcrossWindowsVisibilityRadio.IsChecked = !_settings.ShowOnlyWhenCodexActive;
        FollowMonitorsCheckBox.IsChecked = _settings.FollowCodexAcrossMonitors;
        HideFullscreenCheckBox.IsChecked = _settings.HideInFullscreen;
        AnimationsCheckBox.IsChecked = _settings.AnimationsEnabled;
        CompactPercentageCheckBox.IsChecked = _settings.ShowCompactPercentage;
        ShowOtherAppsCheckBox.IsChecked = _settings.ShowOtherApps;
        NotificationsCheckBox.IsChecked = _settings.NotificationsEnabled;
        UsageReportingCheckBox.IsChecked = _settings.UsageReportingEnabled;
        SystemThemeRadio.IsChecked = _settings.Theme == AppTheme.System;
        DarkThemeRadio.IsChecked = _settings.Theme == AppTheme.Dark;
        LightThemeRadio.IsChecked = _settings.Theme == AppTheme.Light;
        CodexThemeRadio.IsChecked = _settings.Theme == AppTheme.Codex;
        RemainingPrimaryRadio.IsChecked = _settings.PrimaryDisplay == PrimaryUsageDisplay.Remaining;
        UsedPrimaryRadio.IsChecked = _settings.PrimaryDisplay == PrimaryUsageDisplay.Used;
        RightEdgeRadio.IsChecked = _settings.Placement == HorizontalPlacement.RightEdge;
        LeftEdgeRadio.IsChecked = _settings.Placement == HorizontalPlacement.LeftEdge;
        CustomPositionRadio.IsChecked = _settings.Placement == HorizontalPlacement.Custom;
        WarningThresholdTextBox.Text = _settings.WarningThreshold.ToString(CultureInfo.InvariantCulture);
        CriticalThresholdTextBox.Text = _settings.CriticalThreshold.ToString(CultureInfo.InvariantCulture);
        CodexCliPathTextBox.Text = _settings.CodexCliPath;
        RefreshIntervalTextBox.Text = _settings.RefreshIntervalSeconds.ToString(CultureInfo.InvariantCulture);
        UpdatePauseControls();
        UpdatePositionOffsetText();
    }

    private void ThemeRadio_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        var theme = CodexThemeRadio.IsChecked == true ? AppTheme.Codex : LightThemeRadio.IsChecked == true
            ? AppTheme.Light
            : DarkThemeRadio.IsChecked == true
                ? AppTheme.Dark
                : AppTheme.System;
        ThemeManager.Instance.ApplyTheme(theme);
        NativeWindowStyle.ApplyTitleBarTheme(this, ThemeManager.Instance.IsEffectiveDark);
    }

    private async void Window_OnLoaded(object sender, RoutedEventArgs eventArgs)
    {
        await Task.Delay(100);
        if (!IsLoaded)
        {
            return;
        }

        SettingsScrollViewer.ScrollToTop();
        _ = StartAutomaticallyCheckBox.Focus();
    }

    private void Window_OnSourceInitialized(object? sender, EventArgs eventArgs)
    {
        // Keep the Save bar on screen on small or highly scaled displays.
        var available = Math.Max(400, SystemParameters.WorkArea.Height - 24);
        MaxHeight = available;
        MinHeight = Math.Min(MinHeight, available);
        Height = Math.Min(Height, available);
        NativeWindowStyle.ApplyTitleBarTheme(this, ThemeManager.Instance.IsEffectiveDark);
    }

    private void TitleBar_OnMouseLeftButtonDown(object sender, MouseButtonEventArgs eventArgs)
    {
        if (eventArgs.LeftButton != MouseButtonState.Pressed)
        {
            return;
        }

        try
        {
            DragMove();
        }
        catch (InvalidOperationException)
        {
            // The pointer was released before the drag operation began.
        }
    }

    public void ShowFromLauncher()
    {
        IsHiddenByUser = false;
        if (!IsVisible)
        {
            Show();
        }

        Activate();
    }

    private void HideSettingsButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        IsHiddenByUser = true;
        Hide();
    }

    private void CloseSettingsButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        ThemeManager.Instance.ApplyTheme(_settings.Theme);
        Close();
    }

    private async void SaveButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        if (_isSaving)
        {
            return;
        }

        ValidationText.Text = string.Empty;
        SavedStatusText.Text = string.Empty;

        if (CodexOnlyVisibilityRadio.IsChecked == true && OverlayOnlyOnCodexCheckBox.IsChecked == true &&
            CodexEnabledCheckBox.IsChecked != true)
        {
            ValidationText.Text = "Enable Codex or clear Only follow Codex windows.";
            OverlayOnlyOnCodexCheckBox.Focus();
            return;
        }

        var cursorEnabled = CursorEnabledCheckBox.IsChecked == true;
        var cursorAccountUsage = CursorAccountUsageCheckBox.IsChecked == true;
        var cursorEmail = CursorEmailTextBox.Text.Trim();
        if (ClaudeEnabledCheckBox.IsChecked == true &&
            ClaudeStatusLineCheckBox.IsChecked != true &&
            ClaudeAccountUsageCheckBox.IsChecked != true)
        {
            ValidationText.Text = "Choose at least one way to read Claude usage.";
            ClaudeStatusLineCheckBox.Focus();
            return;
        }

        if (cursorEnabled && !cursorAccountUsage &&
            (cursorEmail.Length == 0 || !cursorEmail.Contains('@', StringComparison.Ordinal)))
        {
            ValidationText.Text = "Enter the email address of your Grok Build account.";
            CursorEmailTextBox.Focus();
            return;
        }

        if (!TryReadDouble(WarningThresholdTextBox.Text, out var warningThreshold) ||
            !TryReadDouble(CriticalThresholdTextBox.Text, out var criticalThreshold))
        {
            ValidationText.Text = "Enter numbers for both colour thresholds.";
            WarningThresholdTextBox.Focus();
            return;
        }

        if (warningThreshold < 0 || criticalThreshold > 100 || warningThreshold >= criticalThreshold)
        {
            ValidationText.Text = "Set amber below red. Both values must be between 0 and 100.";
            WarningThresholdTextBox.Focus();
            return;
        }

        if (!int.TryParse(RefreshIntervalTextBox.Text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var interval) ||
            interval is < 15 or > 3_600)
        {
            ValidationText.Text = "Choose a refresh time between 15 and 3600 seconds.";
            SetConnectionSettingsExpanded(true);
            RefreshIntervalTextBox.Focus();
            return;
        }

        var cliPath = CodexCliPathTextBox.Text.Trim();
        if (cliPath.Length > 0 && !File.Exists(cliPath))
        {
            ValidationText.Text = "We couldn’t find the Codex CLI at that path.";
            SetConnectionSettingsExpanded(true);
            CodexCliPathTextBox.Focus();
            return;
        }

        var placement = LeftEdgeRadio.IsChecked == true
            ? HorizontalPlacement.LeftEdge
            : CustomPositionRadio.IsChecked == true
                ? HorizontalPlacement.Custom
                : HorizontalPlacement.RightEdge;
        var primaryDisplay = UsedPrimaryRadio.IsChecked == true
            ? PrimaryUsageDisplay.Used
            : PrimaryUsageDisplay.Remaining;

        var theme = CodexThemeRadio.IsChecked == true ? AppTheme.Codex : LightThemeRadio.IsChecked == true
            ? AppTheme.Light
            : DarkThemeRadio.IsChecked == true
                ? AppTheme.Dark
                : AppTheme.System;

        var updated = (_settings with
        {
            Theme = theme,
            Placement = placement,
            HorizontalOffset = _pendingHorizontalOffset,
            VerticalOffset = _pendingVerticalOffset,
            HideInFullscreen = HideFullscreenCheckBox.IsChecked == true,
            ShowOnlyWhenCodexActive = CodexOnlyVisibilityRadio.IsChecked == true,
            OverlayOnlyOnCodex = OverlayOnlyOnCodexCheckBox.IsChecked == true,
            CodexEnabled = CodexEnabledCheckBox.IsChecked == true,
            ClaudeEnabled = ClaudeEnabledCheckBox.IsChecked == true,
            ClaudeWeeklyPrimary = ClaudeWeeklyPrimaryCheckBox.IsChecked == true,
            ClaudeStatusLineEnabled = ClaudeStatusLineCheckBox.IsChecked == true,
            ClaudeAccountUsageEnabled = ClaudeAccountUsageCheckBox.IsChecked == true,
            ClaudeAutomaticRenewalEnabled = ClaudeAutomaticRenewalCheckBox.IsChecked == true,
            CursorAccountUsageEnabled = cursorAccountUsage,
            CursorEnabled = cursorEnabled,
            CursorAccountEmail = cursorEmail,
            FollowCodexAcrossMonitors = FollowMonitorsCheckBox.IsChecked == true,
            PrimaryDisplay = primaryDisplay,
            WarningThreshold = warningThreshold,
            CriticalThreshold = criticalThreshold,
            AnimationsEnabled = AnimationsCheckBox.IsChecked == true,
            ShowCompactPercentage = CompactPercentageCheckBox.IsChecked == true,
            ShowOtherApps = ShowOtherAppsCheckBox.IsChecked == true,
            NotificationsEnabled = NotificationsCheckBox.IsChecked == true,
            UsageReportingEnabled = UsageReportingCheckBox.IsChecked == true,
            CodexCliPath = cliPath,
            RefreshIntervalSeconds = interval,
            PausedUntil = _pendingPausedUntil
        }).Normalize();

        var requiresRestart =
            !string.Equals(updated.CodexCliPath, _settings.CodexCliPath, StringComparison.OrdinalIgnoreCase) ||
            updated.RefreshIntervalSeconds != _settings.RefreshIntervalSeconds;
        _startAutomatically = StartAutomaticallyCheckBox.IsChecked == true;
        var newCursorKey = CursorKeyPasswordBox.Password.Trim();
        var request = new SettingsSaveRequest(
            updated,
            _startAutomatically,
            newCursorKey.Length > 0 ? newCursorKey : null,
            _removeCursorKeyPending && newCursorKey.Length == 0);

        _isSaving = true;
        SavedStatusText.Text = "Saving…";
        SettingsSaveResult result;
        try
        {
            result = await _saveSettings(request);
        }
        finally
        {
            _isSaving = false;
        }

        if (!IsLoaded)
        {
            return;
        }

        ValidationText.Text = result.Error;
        if (!result.Saved)
        {
            SavedStatusText.Text = string.Empty;
            return;
        }

        _settings = updated;
        _hasCursorKey = result.HasCursorKey;
        _removeCursorKeyPending = false;
        CursorKeyPasswordBox.Clear();
        UpdateCursorControls();
        var savedText = requiresRestart
            ? "Saved. Restart Usage Overlay to use the new CLI path or refresh time."
            : $"Saved at {DateTime.Now:t}.";
        SavedStatusText.Text = result.Error.Length == 0
            ? $"{savedText} {result.Message}".TrimEnd()
            : $"Settings saved with errors. {result.Message}".TrimEnd();
    }

    private void CursorEnabledCheckBox_OnChanged(object sender, RoutedEventArgs eventArgs) => UpdateCursorControls();

    private void ProviderCheckBox_OnChanged(object sender, RoutedEventArgs eventArgs) => UpdateCursorControls();

    private void RemoveCursorKeyButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _removeCursorKeyPending = true;
        CursorKeyPasswordBox.Clear();
        UpdateCursorControls();
    }

    private void UpdateCursorControls()
    {
        ClaudeOptionsPanel.Visibility = ClaudeEnabledCheckBox.IsChecked == true
            ? Visibility.Visible
            : Visibility.Collapsed;
        CursorDetailsPanel.Visibility = CursorEnabledCheckBox.IsChecked == true
            ? Visibility.Visible
            : Visibility.Collapsed;
        CursorAdminPanel.Visibility = CursorAccountUsageCheckBox.IsChecked == true
            ? Visibility.Collapsed
            : Visibility.Visible;
        RemoveCursorKeyButton.IsEnabled = _hasCursorKey && !_removeCursorKeyPending;
        CursorKeyStatusText.Text = _removeCursorKeyPending
            ? "The saved key will be removed when you save."
            : _hasCursorKey
                ? "A key is saved, encrypted for your Windows account. Paste a new one to replace it."
                : "A Grok Build team admin can create one in the Grok Build team dashboard. It’s stored encrypted for your Windows account.";
    }

    private void CancelButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        ThemeManager.Instance.ApplyTheme(_settings.Theme);
        Close();
    }

    private void PauseButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _pendingPausedUntil = IsPaused()
            ? null
            : DateTimeOffset.Now.AddMinutes(15);
        UpdatePauseControls();
    }

    private void MoveLeftButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _pendingHorizontalOffset -= NudgeAmount;
        UpdatePositionOffsetText();
    }

    private void MoveRightButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _pendingHorizontalOffset += NudgeAmount;
        UpdatePositionOffsetText();
    }

    private void MoveUpButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _pendingVerticalOffset += NudgeAmount;
        UpdatePositionOffsetText();
    }

    private void MoveDownButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _pendingVerticalOffset -= NudgeAmount;
        UpdatePositionOffsetText();
    }

    private void ResetPositionButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        RightEdgeRadio.IsChecked = true;
        _pendingHorizontalOffset = 0;
        _pendingVerticalOffset = 0;
        UpdatePositionOffsetText();
    }

    private void ResetAllButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        _settings = new OverlaySettings();
        _startAutomatically = false;
        _pendingPausedUntil = null;
        _pendingHorizontalOffset = 0;
        _pendingVerticalOffset = 0;
        ValidationText.Text = string.Empty;
        SavedStatusText.Text = "Defaults are ready. Select Save to use them.";
        LoadControls();
        ThemeManager.Instance.ApplyTheme(_settings.Theme);
        NativeWindowStyle.ApplyTitleBarTheme(this, ThemeManager.Instance.IsEffectiveDark);
    }

    private void OpenLogsButton_OnClick(object sender, RoutedEventArgs eventArgs) => _openLogs();

    private void ConnectionToggleButton_OnClick(object sender, RoutedEventArgs eventArgs)
    {
        SetConnectionSettingsExpanded(ConnectionSettingsPanel.Visibility != Visibility.Visible);
    }

    private void SetConnectionSettingsExpanded(bool expanded)
    {
        ConnectionSettingsPanel.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
        ConnectionToggleButton.Content = expanded ? "Hide details" : "Show details";
        AutomationProperties.SetName(
            ConnectionToggleButton,
            expanded ? "Hide connection and diagnostics" : "Show connection and diagnostics");
    }

    private void HarooneLink_OnRequestNavigate(object sender, RequestNavigateEventArgs eventArgs)
    {
        try
        {
            Process.Start(new ProcessStartInfo(eventArgs.Uri.AbsoluteUri) { UseShellExecute = true });
        }
        catch (Exception exception) when (exception is Win32Exception or InvalidOperationException)
        {
            ValidationText.Text = "We couldn’t open Haroone.com in your browser.";
        }

        eventArgs.Handled = true;
    }

    private void Window_OnKeyDown(object sender, System.Windows.Input.KeyEventArgs eventArgs)
    {
        if (eventArgs.Key == Key.Escape)
        {
            ThemeManager.Instance.ApplyTheme(_settings.Theme);
            Close();
            eventArgs.Handled = true;
            return;
        }

        if (eventArgs.Key == Key.S && Keyboard.Modifiers.HasFlag(ModifierKeys.Control))
        {
            SaveButton_OnClick(this, new RoutedEventArgs());
            eventArgs.Handled = true;
        }
    }

    private bool IsPaused() => _pendingPausedUntil is { } pausedUntil && pausedUntil > DateTimeOffset.Now;

    private void UpdatePauseControls()
    {
        if (IsPaused())
        {
            PauseButton.Content = "Resume now";
            PauseStatusText.Text = $"Paused until {_pendingPausedUntil!.Value.LocalDateTime:t}";
        }
        else
        {
            PauseButton.Content = "Pause 15 min";
            PauseStatusText.Text = "Usage Overlay is running.";
        }
    }

    private void UpdatePositionOffsetText()
    {
        PositionOffsetText.Text =
            $"Position offset: X {_pendingHorizontalOffset:+0;-0;0}px, " +
            $"Y {_pendingVerticalOffset:+0;-0;0}px";
    }

    private static bool TryReadDouble(string value, out double result)
    {
        return double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out result) ||
               double.TryParse(value, NumberStyles.Float, CultureInfo.CurrentCulture, out result);
    }
}

public sealed record ProviderSettingsStatus(
    string Codex,
    string Claude,
    string Cursor,
    bool HasCursorKey,
    string ClaudeSettingsPath);

public sealed record SettingsSaveResult(bool Saved, bool HasCursorKey, string Error, string Message = "");

public sealed record SettingsSaveRequest(
    OverlaySettings Settings,
    bool StartAutomatically,
    string? NewCursorKey,
    bool RemoveCursorKey);
