// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Media;

namespace LappgNotch;

/// <summary>Hình tự vẽ, luôn sắc nét ở mọi tỉ lệ màn hình.</summary>
internal abstract class Visual : FrameworkElement
{
    public static readonly DependencyProperty BrushProperty = Register<Visual, Brush?>(nameof(Brush), null);
    public Brush? Brush { get => (Brush?)GetValue(BrushProperty); set => SetValue(BrushProperty, value); }

    protected static DependencyProperty Register<TOwner, T>(string name, T initial) => DependencyProperty.Register(
        name, typeof(T), typeof(TOwner), new FrameworkPropertyMetadata(initial, FrameworkPropertyMetadataOptions.AffectsRender));

    protected static Pen RoundPen(Brush? brush, double width) =>
        new(brush, width) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
}

/// <summary>Bóng đổ ghép từ các lớp mờ. DropShadowEffect tính bằng CPU trên cửa sổ trong suốt nên quá nặng.</summary>
internal sealed class Shadow : Visual
{
    protected override void OnRender(DrawingContext context)
    {
        const int spread = 16;
        const double corner = 14;
        for (var distance = spread; distance >= 0; distance--)
        {
            var alpha = (byte)Math.Round(9 * Math.Pow(1 - distance / (spread + 1.0), 1.4));
            var box = new Rect(0, 3, ActualWidth, ActualHeight);
            box.Inflate(distance, distance);
            context.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(alpha, 0, 0, 0)), null, box, corner + distance, corner + distance);
        }
    }
}

/// <summary>Dấu riêng của từng trợ lý: chùm tia cho Claude, vầng trăng khuyết cho Hermes.</summary>
internal sealed class AgentMark : Visual
{
    public static readonly DependencyProperty AgentProperty = Register<AgentMark, Agent>(nameof(Agent), Agent.Claude);
    public Agent Agent { get => (Agent)GetValue(AgentProperty); set => SetValue(AgentProperty, value); }

    protected override void OnRender(DrawingContext context)
    {
        var size = Math.Min(ActualWidth, ActualHeight);
        var center = new Point(ActualWidth / 2, ActualHeight / 2);
        if (Agent == Agent.Claude)
        {
            var pen = RoundPen(Brush, size * 0.115);
            for (var i = 0; i < 5; i++)
            {
                var angle = Math.PI * i / 5 - Math.PI / 2;
                var arm = new Vector(Math.Cos(angle), Math.Sin(angle)) * size * 0.43;
                context.DrawLine(pen, center - arm, center + arm);
            }
            return;
        }
        var radius = size * 0.42;
        context.DrawEllipse(null, new Pen(Brush, size * 0.11), center, radius, radius);
        var half = new StreamGeometry();
        using (var path = half.Open())
        {
            path.BeginFigure(center + new Vector(0, -radius), true, true);
            path.ArcTo(center + new Vector(0, radius), new Size(radius, radius), 0, false, SweepDirection.Counterclockwise, false, false);
        }
        context.DrawGeometry(Brush, null, half);
    }
}

/// <summary>Vòng tiến độ quanh dấu của trợ lý.</summary>
internal sealed class Ring : Visual
{
    public static readonly DependencyProperty ValueProperty = Register<Ring, double>(nameof(Value), 0);
    public static readonly DependencyProperty TrackProperty = Register<Ring, Brush?>(nameof(Track), null);
    public double Value { get => (double)GetValue(ValueProperty); set => SetValue(ValueProperty, value); }
    public Brush? Track { get => (Brush?)GetValue(TrackProperty); set => SetValue(TrackProperty, value); }

    protected override void OnRender(DrawingContext context)
    {
        const double width = 2.25;
        var radius = (Math.Min(ActualWidth, ActualHeight) - width) / 2;
        var center = new Point(ActualWidth / 2, ActualHeight / 2);
        var value = Math.Clamp(Value, 0, 1);
        context.DrawEllipse(null, new Pen(value >= 1 ? Brush : Track, width), center, radius, radius);
        if (value is <= 0 or >= 1) return;
        var angle = 2 * Math.PI * value;
        var arc = new StreamGeometry();
        using (var path = arc.Open())
        {
            path.BeginFigure(center + new Vector(0, -radius), false, false);
            path.ArcTo(center + new Vector(Math.Sin(angle), -Math.Cos(angle)) * radius, new Size(radius, radius), 0,
                value > 0.5, SweepDirection.Clockwise, true, false);
        }
        context.DrawGeometry(null, RoundPen(Brush, width), arc);
    }
}

/// <summary>Đường biểu diễn các giá trị 0–1, tô nhạt dần xuống đáy. Giá trị mới nhất ở mép phải.</summary>
internal sealed class Sparkline : Visual
{
    public static readonly DependencyProperty ValuesProperty = Register<Sparkline, IReadOnlyList<double>?>(nameof(Values), null);
    public IReadOnlyList<double>? Values { get => (IReadOnlyList<double>?)GetValue(ValuesProperty); set => SetValue(ValuesProperty, value); }

    protected override void OnRender(DrawingContext context)
    {
        if (Values is not { Count: > 1 } values || Brush is not SolidColorBrush brush) return;
        const double width = 1.75;
        var step = (ActualWidth - width) / (AppModel.Capacity - 1);
        var points = values.Select((value, i) => new Point(
            ActualWidth - width / 2 - (values.Count - 1 - i) * step,
            ActualHeight - width / 2 - Math.Clamp(value, 0, 1) * (ActualHeight - width))).ToList();
        var fill = new LinearGradientBrush(Palette.Fade(brush, 0x66), Palette.Fade(brush, 0x05), 90);
        context.DrawGeometry(fill, null, Curve(points, isArea: true));
        context.DrawGeometry(null, RoundPen(brush, width), Curve(points, isArea: false));
    }

    private StreamGeometry Curve(List<Point> points, bool isArea)
    {
        var geometry = new StreamGeometry();
        using var path = geometry.Open();
        path.BeginFigure(isArea ? new Point(points[0].X, ActualHeight) : points[0], isArea, isArea);
        if (isArea) path.LineTo(points[0], false, false);
        // Tay nắm nằm ngang nên đường cong không vượt quá giá trị thật.
        foreach (var (from, to) in points.Zip(points.Skip(1)))
        {
            var middle = (from.X + to.X) / 2;
            path.BezierTo(new Point(middle, from.Y), new Point(middle, to.Y), to, true, true);
        }
        if (isArea) path.LineTo(new Point(points[^1].X, ActualHeight), false, false);
        return geometry;
    }
}
