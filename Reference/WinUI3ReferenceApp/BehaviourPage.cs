using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace WinUI3ReferenceApp;

/* Controls that report their state, for Tests/Scripts/Compare-Behaviour.ps1:
   it writes "N name" to command.txt in --behaviour-dir, this puts every
   control back to its start and focuses the named one, and state.txt always
   holds where things stand, led by that N. ThemeDemo's behaviour page
   (TDBehaviourView.m) does the same; keep the two in step. */
internal static class BehaviourPage
{
    public static void Build(StackPanel host)
    {
        var arguments = Environment.GetCommandLineArgs();
        var at = Array.IndexOf(arguments, "--behaviour-dir");
        var directory = at >= 0 && at + 1 < arguments.Length ? arguments[at + 1] : null;
        var canvas = new Canvas { Width = 720, Height = 240, HorizontalAlignment = HorizontalAlignment.Left };
        var clicks = 0;
        var dialogResult = "none";
        var menuPicked = "none";
        ContentDialog? dialog = null;
        var sequence = "0";

        void Place(FrameworkElement element, string name, double left, double top)
        {
            element.Name = name;
            Canvas.SetLeft(element, left);
            Canvas.SetTop(element, top);
            canvas.Children.Add(element);
        }

        Place(new Microsoft.UI.Xaml.Shapes.Rectangle
        {
            Width = 8,
            Height = 8,
            Fill = new SolidColorBrush(Color.FromArgb(255, 255, 0, 255))
        }, "marker", 0, 0);
        var button = new Button { Content = "Button", Width = 120 };
        button.Click += (_, _) => clicks++;
        Place(button, "button", 16, 24);
        var check = new CheckBox { Content = "Check" };
        Place(check, "check", 152, 24);
        var radios = new List<RadioButton>();
        for (var index = 0; index < 3; index++)
        {
            var radio = new RadioButton { Content = "Radio", GroupName = "behaviour" };
            Place(radio, "radio" + (index + 1), 288, 24 + 40 * index);
            radios.Add(radio);
        }
        var toggle = new ToggleSwitch { OnContent = "", OffContent = "" };
        Place(toggle, "switch", 424, 24);
        var slider = new Slider { Minimum = 0, Maximum = 100, Width = 160 };
        Place(slider, "slider", 520, 24);
        var combo = new ComboBox { Width = 160 };
        foreach (var item in new[] { "One", "Two", "Three" }) combo.Items.Add(item);
        Place(combo, "combo", 520, 88);
        var text = new TextBox { Width = 200 };
        Place(text, "text", 16, 88);
        var flyout = new MenuFlyout();
        foreach (var item in new[] { "First", "Second", "Third" })
        {
            var entry = new MenuFlyoutItem { Text = item };
            entry.Click += (_, _) => menuPicked = item;
            flyout.Items.Add(entry);
        }
        Place(new Button { Content = "Menu", Width = 120, ContextFlyout = flyout }, "menu", 16, 152);
        var opener = new Button { Content = "Dialog", Width = 120 };
        opener.Click += async (_, _) =>
        {
            dialog = new ContentDialog
            {
                Title = "Dialog",
                Content = "Text",
                PrimaryButtonText = "OK",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
                XamlRoot = canvas.XamlRoot
            };
            var result = await dialog.ShowAsync();
            dialogResult = result == ContentDialogResult.Primary ? "ok" : "cancel";
            dialog = null;
        };
        Place(opener, "dialog", 152, 152);
        host.Children.Add(canvas);
        if (directory is null)
        {
            return;
        }

        string Name(object? element)
        {
            for (var current = element as DependencyObject; current is not null; current = VisualTreeHelper.GetParent(current))
            {
                if (current is FrameworkElement named && canvas.Children.Contains(named))
                {
                    return named.Name;
                }
            }
            return "other";
        }

        var last = "";
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(30) };
        timer.Tick += (_, _) =>
        {
            // The window builds its first page twice, and drops the first.
            if (!canvas.IsLoaded || canvas.XamlRoot is null)
            {
                return;
            }
            try
            {
                var parts = File.ReadAllText(Path.Combine(directory, "command.txt")).Trim().Split(' ');
                if (parts.Length == 2 && parts[0] != sequence)
                {
                    dialog?.Hide();
                    flyout.Hide();
                    combo.IsDropDownOpen = false;
                    check.IsChecked = false;
                    radios[0].IsChecked = true;
                    toggle.IsOn = false;
                    slider.Value = 50;
                    combo.SelectedIndex = 0;
                    text.Text = "Text";
                    var target = canvas.Children.OfType<Control>().First(control => control.Name == parts[1]);
                    target.Focus(FocusState.Keyboard);
                    text.Select(0, 4);
                    clicks = 0;
                    dialogResult = menuPicked = "none";
                    sequence = parts[0];
                }
            }
            catch (IOException)
            {
            }
            var open = dialog is not null ? "dialog" : flyout.IsOpen ? "menu" : combo.IsDropDownOpen ? "combo" : "none";
            var state = $"seq={sequence} focus={(open == "none" ? Name(FocusManager.GetFocusedElement(canvas.XamlRoot)) : "popup")}"
                + $" clicks={clicks} check={(check.IsChecked == true ? 1 : 0)}"
                + $" radio={radios.FindIndex(radio => radio.IsChecked == true) + 1} switch={(toggle.IsOn ? 1 : 0)}"
                + $" slider={Math.Round(slider.Value)} combo={combo.SelectedItem} text={text.Text.Replace(' ', '_')}"
                + $" open={open} dialog={dialogResult} menu={menuPicked}";
            if (state == last)
            {
                return;
            }
            try
            {
                File.WriteAllText(Path.Combine(directory, "state.txt"), state + " end");
                last = state;
            }
            catch (IOException)
            {
            }
        };
        timer.Start();
    }
}
