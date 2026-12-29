// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows.Markup;

namespace LappgNotch;

/// <summary>Dùng trong XAML: <c>{app:Tr 'Mạng', 'Network'}</c>.</summary>
public sealed class TrExtension(string vietnamese, string english) : MarkupExtension
{
    public override object ProvideValue(IServiceProvider serviceProvider) => Tr(vietnamese, english);
}
