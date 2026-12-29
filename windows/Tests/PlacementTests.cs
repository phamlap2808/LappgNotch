// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using LappgNotch;
using Xunit;

public class PlacementTests
{
    private static readonly Box Monitor = new(0, 0, 1920, 1080), Bottom = new(0, 1032, 1920, 1080), Tray = new(1700, 1032, 1920, 1080);

    [Fact]
    public void StripSitsLeftOfTrayAndCentered() =>
        Assert.Equal((1700 - 8 - 130, 1036), Placement.Strip(Bottom, Tray, 130, 40, 1));

    [Fact]
    public void StripScalesGapWithDpi() =>
        Assert.Equal((2500 - 12 - 200, 1368 + 6), Placement.Strip(new(0, 1368, 2880, 1440), new(2500, 1368, 2880, 1440), 200, 60, 1.5));

    [Fact]
    public void StripFallsBackWithoutTray()
    {
        Assert.Equal(1920 - 220 - 8 - 130, Placement.Strip(Bottom, null, 130, 40, 1)?.X);
        Assert.Equal(1920 - 220 - 8 - 130, Placement.Strip(Bottom, new(0, 0, 0, 0), 130, 40, 1)?.X);
    }

    [Fact]
    public void StripNeverCoversAppIcons()
    {
        Assert.NotNull(Placement.Strip(Bottom, Tray, 130, 40, 1, occupied: 1700 - 8 - 130 - 8));
        Assert.Null(Placement.Strip(Bottom, Tray, 130, 40, 1, occupied: 1700 - 8 - 130 - 7));
    }

    [Fact]
    public void StripHidesOnVerticalTaskbar() => Assert.Null(Placement.Strip(new(0, 0, 62, 1080), null, 130, 40, 1));

    [Fact]
    public void FlyoutCentersOnStripAboveTaskbar() =>
        Assert.Equal((1200 + 65 - 190, 1032 - 12 - 300), Placement.Flyout(new(1200, 1036, 1330, 1076), Bottom, Monitor, 380, 300, 1));

    [Fact]
    public void FlyoutStaysOnScreen() =>
        Assert.Equal(1920 - 12 - 380, Placement.Flyout(new(1780, 1036, 1910, 1076), Bottom, Monitor, 380, 300, 1).X);

    [Fact]
    public void FlyoutHandlesHiddenTopAndSecondMonitor()
    {
        // Tự ẩn: thanh tác vụ chỉ còn ló 2 px.
        Assert.Equal(1078 - 12 - 300, Placement.Flyout(new(1200, 1082, 1330, 1122), new(0, 1078, 1920, 1126), Monitor, 380, 300, 1).Y);
        Assert.Equal(48 + 12, Placement.Flyout(new(1200, 4, 1330, 44), new(0, 0, 1920, 48), Monitor, 380, 300, 1).Y);
        var left = new Box(-1920, 0, 0, 1080);
        Assert.Equal(-12 - 380, Placement.Flyout(new(-140, 1036, -10, 1076), new(-1920, 1032, 0, 1080), left, 380, 300, 1).X);
    }

    [Fact]
    public void FormatsNumbers()
    {
        Assert.Equal("–", Format.Percent(null));
        Assert.Equal("42%", Format.Percent(0.42));
        Assert.Equal("420 KB/s", Format.Rate(420_000));
        Assert.Equal(Tr("3,4 MB/s", "3.4 MB/s"), Format.Rate(3_400_000));
        Assert.Equal("3:05", Format.Elapsed(TimeSpan.FromSeconds(185)));
        Assert.Equal("1:01:05", Format.Elapsed(TimeSpan.FromSeconds(3665)));
    }

    [Fact]
    public void ToastsWithControlsAndAgentsStayNative()
    {
        Assert.True(Toast.CanReplace("Mail", "Thư mới", hasOwnControls: false));
        Assert.False(Toast.CanReplace("Teams", "Cuộc gọi đến", hasOwnControls: true));
        Assert.False(Toast.CanReplace("Claude", "Đã xong", hasOwnControls: false));
        Assert.False(Toast.CanReplace("Mail", "", hasOwnControls: false));
    }

    [Fact]
    public void HistoryKeepsNewestFirstWithinCapacity()
    {
        var history = new History();
        for (var i = 1; i <= 130; i++) history.Add(new(new Toast("Mail", $"{i}", ""), null, DateTime.Now));
        Assert.Equal(History.Capacity, history.Items.Count);
        Assert.Equal("130", history.Items[0].Title);
        history.MarkRead();
        Assert.Equal(0, history.Unread);
        history.Add(new(new Toast("Mail", "mới", ""), null, DateTime.Now));
        history.Remove(history.Items[1]);
        Assert.Equal(1, history.Unread);
        history.Remove(history.Items[0]);
        Assert.Equal((0, History.Capacity - 2), (history.Unread, history.Items.Count));
    }
}
