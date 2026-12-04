package Plugins::HAScreenSaver::Plugin;

use strict;
use warnings;

use base qw(Slim::Plugin::Base);

use Digest::SHA qw(sha1_hex);
use File::Basename qw(dirname);
use File::Spec::Functions qw(catfile);
use JSON::XS::VersionOneAndTwo;
use POSIX qw(strftime);

use Slim::Control::Request;
use Slim::Networking::SimpleAsyncHTTP;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Web::Pages;

our $VERSION = '2.1.0';

my $log = Slim::Utils::Log->addLogCategory({
    category     => 'plugin.hascreensaver',
    defaultLevel => 'ERROR',
    description  => 'PLUGIN_HASCREENSAVER',
});

my $prefs = preferences('plugin.hascreensaver');

my %ALLOWED_FONTS = map { $_ => 1 } (
    'FreeSansBold',
    'FreeSans',
    'FreeMonoBold',
    'FreeSerifBold',
);

my %ALLOWED_BACKGROUNDS = map { $_ => 1 } (
    'slate',
    'black',
    'midnight',
    'ember',
    'forest',
    'graphite',
    'velvet',
    'silver',
);

my %ALLOWED_WEATHER_SIZES = map { $_ => 1 } (
    'large',
    'compact',
);

my %ALLOWED_LABEL_SIZES = map { $_ => 1 } (
    'default',
    'medium',
    'large',
);

my %ALLOWED_SCALE_SIZES = map { $_ => 1 } (
    'compact',
    'default',
    'large',
);

my %INACTIVE_ALERT_STATES = map { $_ => 1 } (
    '',
    'off',
    'closed',
    'close',
    'none',
    'ok',
    'normal',
    'clear',
    'false',
    '0',
    'unknown',
    'unavailable',
);

my %WEATHER_ICON_MAP = (
    'sunny'           => 'sunny',
    'clear'           => 'sunny',
    'clear-night'     => 'clear_night',
    'partlycloudy'    => 'partlycloudy',
    'partly-cloudy'   => 'partlycloudy',
    'cloudy'          => 'cloudy',
    'overcast'        => 'cloudy',
    'rainy'           => 'rainy',
    'rain'            => 'rainy',
    'pouring'         => 'pouring',
    'hail'            => 'hail',
    'snowy'           => 'snowy',
    'snow'            => 'snowy',
    'snowy-rainy'     => 'snowy_rainy',
    'fog'             => 'fog',
    'mist'            => 'fog',
    'lightning'       => 'lightning',
    'lightning-rainy' => 'lightning_rainy',
    'windy'           => 'windy',
    'windy-variant'   => 'windy_variant',
    'exceptional'     => 'exceptional',
);

# Fallback English labels for binary_sensor device_class when HA /api/template
# is unavailable or running HA < 2024.3. Index 0 = 'on', Index 1 = 'off'.
my %BINARY_DEVICE_CLASS_MAP = (
    'door'             => ['Open', 'Closed'],
    'window'           => ['Open', 'Closed'],
    'garage_door'      => ['Open', 'Closed'],
    'opening'          => ['Open', 'Closed'],
    'lock'             => ['Unlocked', 'Locked'],
    'motion'           => ['Detected', 'Clear'],
    'occupancy'        => ['Detected', 'Clear'],
    'smoke'            => ['Detected', 'Clear'],
    'gas'              => ['Detected', 'Clear'],
    'co'               => ['Detected', 'Clear'],
    'sound'            => ['Detected', 'Clear'],
    'vibration'        => ['Detected', 'Clear'],
    'tamper'           => ['Detected', 'Clear'],
    'presence'         => ['Home', 'Away'],
    'moisture'         => ['Wet', 'Dry'],
    'battery'          => ['Low', 'Normal'],
    'battery_charging' => ['Charging', 'Not charging'],
    'connectivity'     => ['Connected', 'Disconnected'],
    'plug'             => ['Plugged in', 'Unplugged'],
    'power'            => ['On', 'Off'],
    'running'          => ['Running', 'Not running'],
    'problem'          => ['Problem', 'OK'],
    'safety'           => ['Unsafe', 'Safe'],
    'cold'             => ['Cold', 'Normal'],
    'heat'             => ['Hot', 'Normal'],
    'light'            => ['Light detected', 'No light'],
    'moving'           => ['Moving', 'Stopped'],
    'update'           => ['Update available', 'Up-to-date'],
);

# Fallback English labels for non-binary domains (lock.*, cover.*, person.*, etc.)
my %DOMAIN_STATE_MAP = (
    'locked'      => 'Locked',
    'unlocked'    => 'Unlocked',
    'locking'     => 'Locking',
    'unlocking'   => 'Unlocking',
    'jammed'      => 'Jammed',
    'open'        => 'Open',
    'closed'      => 'Closed',
    'opening'     => 'Opening',
    'closing'     => 'Closing',
    'home'        => 'Home',
    'not_home'    => 'Away',
    'armed_away'  => 'Armed away',
    'armed_home'  => 'Armed home',
    'armed_night' => 'Armed night',
    'disarmed'    => 'Disarmed',
    'triggered'   => 'Triggered',
    'on'          => 'On',
    'off'         => 'Off',
);

sub initPlugin {
    my $class = shift;

    $prefs->init({
        ha_url           => '',
        ha_token         => '',
        poll_interval    => 60,
        font_name        => 'FreeSansBold',
        background_style => 'slate',
        weather_size     => 'large',
        label_size       => 'default',
        label_bold       => '0',
        value_size       => 'default',
        clock_size       => 'default',
        clock_color      => '',
        value_color      => '',
        label_color      => '',
        unit_color       => '',
        weather_entity   => '',
        alert_entity     => '',
        alert_label      => 'Open',
        sensor1_entity   => '',
        sensor1_label    => '',
        sensor1_decimals => '1',
        sensor1_unit     => '',
        sensor2_entity   => '',
        sensor2_label    => '',
        sensor2_decimals => '1',
        sensor2_unit     => '',
        sensor3_entity   => '',
        sensor3_label    => '',
        sensor3_decimals => '1',
        sensor3_unit     => '',
        sensor4_entity   => '',
        sensor4_label    => '',
        sensor4_decimals => '1',
        sensor4_unit     => '',
    });

    if (main::WEBUI) {
        require Plugins::HAScreenSaver::Settings;
        Plugins::HAScreenSaver::Settings->new;

        require Plugins::HAScreenSaver::PlayerSettings;
        Plugins::HAScreenSaver::PlayerSettings->new;
    }

    # Player-aware live sensor + alarm query (stateless, zero caching)
    Slim::Control::Request::addDispatch(
        ['hascreensaver', 'sensors'],
        [0, 1, 0, \&handleSensorsRequest]
    );

    # Stateless event trigger so HA automations can push an immediate refresh
    Slim::Control::Request::addDispatch(
        ['hascreensaver', 'refresh'],
        [0, 0, 0, \&handleRefreshRequest]
    );

    # Self-hosted local AppletInstaller repository endpoints
    Slim::Web::Pages->addPageFunction(
        qr/^plugins\/HAScreenSaver\/repo\.xml$/,
        \&handleRepoXml
    );
    Slim::Web::Pages->addPageFunction(
        qr/^plugins\/HAScreenSaver\/HAScreenSaver\.zip$/,
        \&handleAppletZip
    );

    # Register native Jive extension provider so Squeezebox Radios discover and
    # download the bundled applet directly from LMS over plain HTTP (no HTTPS
    # failure on SqueezeOS and no extra repository URL required).
    eval {
        require Slim::Control::Jive;
        Slim::Control::Jive::registerExtensionProvider('hascreensaver', \&getJiveExtensions);
    };

    $class->SUPER::initPlugin(@_);
}

sub shutdownPlugin {
    my $class = shift;

    eval {
        require Slim::Control::Jive;
        Slim::Control::Jive::removeExtensionProvider('hascreensaver');
    };

    $class->SUPER::shutdownPlugin(@_) if $class->can('SUPER::shutdownPlugin');
}

sub getDisplayName {
    return 'PLUGIN_HASCREENSAVER';
}

sub resolveHAConfig {
    my ($prefObj, $envRef) = @_;
    $envRef ||= \%ENV;

    my $customUrl   = _trim($prefObj->get('ha_url'));
    my $customToken = _trim($prefObj->get('ha_token'));

    if ($customUrl ne '') {
        $customUrl =~ s{/+$}{};
        return ($customUrl, $customToken, 'custom');
    }

    my $supToken = _trim($envRef->{SUPERVISOR_TOKEN});
    if ($supToken ne '') {
        return ('http://supervisor/core', $supToken, 'supervisor');
    }

    return ('', '', 'unconfigured');
}

sub sanitizePollInterval {
    my ($val) = @_;
    $val = 60 unless defined $val && $val =~ /^\d+$/;
    $val = 10  if $val < 10;
    $val = 300 if $val > 300;
    return int($val);
}

sub sanitizeFontName {
    my ($font) = @_;
    $font = _trim($font);
    return $ALLOWED_FONTS{$font} ? $font : 'FreeSansBold';
}

sub sanitizeBackgroundStyle {
    my ($style) = @_;
    $style = lc(_trim($style));
    return $ALLOWED_BACKGROUNDS{$style} ? $style : 'slate';
}

sub sanitizeWeatherSize {
    my ($size) = @_;
    $size = lc(_trim($size));
    return $ALLOWED_WEATHER_SIZES{$size} ? $size : 'large';
}

sub sanitizeLabelSize {
    my ($size) = @_;
    $size = lc(_trim($size));
    return $ALLOWED_LABEL_SIZES{$size} ? $size : 'default';
}

sub sanitizeScaleSize {
    my ($size) = @_;
    $size = lc(_trim($size));
    return $ALLOWED_SCALE_SIZES{$size} ? $size : 'default';
}

sub sanitizeBoolFlag {
    my ($val) = @_;
    $val = _trim($val);
    return ($val eq '1' || lc($val) eq 'true') ? '1' : '0';
}

sub sanitizeHexColor {
    my ($val) = @_;
    $val = _trim($val);
    return '' if $val eq '';
    if ($val =~ /^#?([0-9A-Fa-f]{6})$/) {
        return '#' . uc($1);
    }
    return '';
}

sub playerPrefKeys {
    return (
        'player_font_name',
        'player_background_style',
        'player_weather_size',
        'player_label_size',
        'player_label_bold',
        'player_value_size',
        'player_clock_size',
        'player_clock_color',
        'player_value_color',
        'player_label_color',
        'player_unit_color',
        'player_weather_entity',
        'player_alert_entity',
        'player_alert_label',
        map {
            (
                "player_sensor${_}_entity",
                "player_sensor${_}_label",
                "player_sensor${_}_decimals",
                "player_sensor${_}_unit",
            )
        } (1 .. 4)
    );
}

my %HIDDEN_OVERRIDE_ALIASES = map { $_ => 1 } qw(none nothing empty spacer -);

sub isHiddenOverride {
    my ($val) = @_;
    my $norm = lc(_trim($val));
    return $HIDDEN_OVERRIDE_ALIASES{$norm} ? 1 : 0;
}

# "a|b|c" rotation: return part $idx; missing parts reuse the last given part.
# $idx undef (single-entity slot) returns the whole value, so a literal "|" survives.
sub _rotationPart {
    my ($val, $idx) = @_;
    return _trim(defined $val ? $val : '') unless defined $idx;
    my @parts = map { _trim($_) } split /\|/, (defined $val ? $val : ''), -1;
    return '' unless @parts;
    return $idx < @parts ? $parts[$idx] : $parts[-1];
}

sub resolveEffectiveConfig {
    my ($prefObj, $client, $now) = @_;
    $now = time() unless defined $now;

    my $cprefs = ($client && $prefObj && $prefObj->can('client'))
        ? $prefObj->client($client)
        : undef;

    my $hasOverrides = 0;
    my $pollInterval = sanitizePollInterval($prefObj ? $prefObj->get('poll_interval') : undef);

    my $pFont = $cprefs ? _trim($cprefs->get('player_font_name')) : '';
    my $fontName;
    if ($pFont ne '') {
        $hasOverrides = 1;
        $fontName     = sanitizeFontName($pFont);
    } else {
        $fontName = sanitizeFontName($prefObj ? $prefObj->get('font_name') : undef);
    }

    my $pBg = $cprefs ? _trim($cprefs->get('player_background_style')) : '';
    my $backgroundStyle;
    if ($pBg ne '') {
        $hasOverrides    = 1;
        $backgroundStyle = sanitizeBackgroundStyle($pBg);
    } else {
        $backgroundStyle = sanitizeBackgroundStyle($prefObj ? $prefObj->get('background_style') : undef);
    }

    my $pWeatherSize = $cprefs ? _trim($cprefs->get('player_weather_size')) : '';
    my $weatherSize;
    if ($pWeatherSize ne '') {
        $hasOverrides = 1;
        $weatherSize  = sanitizeWeatherSize($pWeatherSize);
    } else {
        $weatherSize = sanitizeWeatherSize($prefObj ? $prefObj->get('weather_size') : undef);
    }

    my $pLabelSize = $cprefs ? _trim($cprefs->get('player_label_size')) : '';
    my $labelSize;
    if ($pLabelSize ne '') {
        $hasOverrides = 1;
        $labelSize    = sanitizeLabelSize($pLabelSize);
    } else {
        $labelSize = sanitizeLabelSize($prefObj ? $prefObj->get('label_size') : undef);
    }

    my $pLabelBold = $cprefs ? _trim($cprefs->get('player_label_bold')) : '';
    my $labelBold;
    if (defined $pLabelBold && $pLabelBold ne '') {
        $hasOverrides = 1;
        $labelBold    = sanitizeBoolFlag($pLabelBold);
    } else {
        $labelBold = sanitizeBoolFlag($prefObj ? $prefObj->get('label_bold') : undef);
    }

    my $pValueSize = $cprefs ? _trim($cprefs->get('player_value_size')) : '';
    my $valueSize;
    if ($pValueSize ne '') {
        $hasOverrides = 1;
        $valueSize    = sanitizeScaleSize($pValueSize);
    } else {
        $valueSize = sanitizeScaleSize($prefObj ? $prefObj->get('value_size') : undef);
    }

    my $pClockSize = $cprefs ? _trim($cprefs->get('player_clock_size')) : '';
    my $clockSize;
    if ($pClockSize ne '') {
        $hasOverrides = 1;
        $clockSize    = sanitizeScaleSize($pClockSize);
    } else {
        $clockSize = sanitizeScaleSize($prefObj ? $prefObj->get('clock_size') : undef);
    }

    my %resolvedColors;
    for my $ckey (qw(clock_color value_color label_color unit_color)) {
        my $pCol = $cprefs ? sanitizeHexColor($cprefs->get("player_$ckey")) : '';
        if ($pCol ne '') {
            $hasOverrides          = 1;
            $resolvedColors{$ckey} = $pCol;
        } else {
            $resolvedColors{$ckey} = sanitizeHexColor($prefObj ? $prefObj->get($ckey) : undef);
        }
    }

    my $pWeather = $cprefs ? _trim($cprefs->get('player_weather_entity')) : '';
    my $weatherEntity;
    if (isHiddenOverride($pWeather)) {
        $hasOverrides  = 1;
        $weatherEntity = '';
    } elsif ($pWeather ne '') {
        $hasOverrides  = 1;
        $weatherEntity = $pWeather;
    } else {
        $weatherEntity = $prefObj ? _trim($prefObj->get('weather_entity')) : '';
    }

    my $pAlert = $cprefs ? _trim($cprefs->get('player_alert_entity')) : '';
    my ($alertEntity, $alertLabel);
    if (isHiddenOverride($pAlert)) {
        $hasOverrides = 1;
        $alertEntity  = '';
        $alertLabel   = '';
    } elsif ($pAlert ne '') {
        $hasOverrides = 1;
        $alertEntity  = $pAlert;
        $alertLabel   = _trim($cprefs->get('player_alert_label'));
    } else {
        $alertEntity = $prefObj ? _trim($prefObj->get('alert_entity')) : '';
        $alertLabel  = $prefObj ? _trim($prefObj->get('alert_label'))  : '';
    }

    my @slots;
    for my $i (1 .. 4) {
        my $pEntity = $cprefs ? _trim($cprefs->get("player_sensor${i}_entity")) : '';
        my ($entity, $label, $dec, $unit);
        if (isHiddenOverride($pEntity)) {
            $hasOverrides = 1;
            next;
        } elsif ($pEntity ne '') {
            $hasOverrides = 1;
            $dec = _trim($cprefs->get("player_sensor${i}_decimals"));
            if ($dec eq '' && $prefObj) {
                $dec = _trim($prefObj->get("sensor${i}_decimals"));
            }
            $entity = $pEntity;
            $label  = $cprefs->get("player_sensor${i}_label");
            $unit   = $cprefs->get("player_sensor${i}_unit");
        } else {
            my $gEntity = $prefObj ? _trim($prefObj->get("sensor${i}_entity")) : '';
            next if $gEntity eq '' || isHiddenOverride($gEntity);
            $entity = $gEntity;
            $label  = $prefObj->get("sensor${i}_label");
            $dec    = $prefObj->get("sensor${i}_decimals");
            $unit   = $prefObj->get("sensor${i}_unit");
        }

        # Stateless rotation: only the entity active in this poll window is fetched.
        my @entities = grep { $_ ne '' } map { _trim($_) } split /\|/, $entity;
        next unless @entities;
        my $pick = int($now / $pollInterval) % scalar(@entities);
        my $part = @entities > 1 ? $pick : undef;
        push @slots, {
            index    => scalar(@slots),
            slot     => $i,
            entity   => $entities[$pick],
            label    => _rotationPart($label, $part),
            decimals => _rotationPart($dec,   $part),
            unit     => _rotationPart($unit,  $part),
        };
    }

    return {
        poll_interval    => $pollInterval,
        font_name        => $fontName,
        background_style => $backgroundStyle,
        weather_size     => $weatherSize,
        label_size       => $labelSize,
        label_bold       => $labelBold,
        value_size       => $valueSize,
        clock_size       => $clockSize,
        clock_color      => $resolvedColors{clock_color},
        value_color      => $resolvedColors{value_color},
        label_color      => $resolvedColors{label_color},
        unit_color       => $resolvedColors{unit_color},
        weather_entity   => $weatherEntity,
        alert_entity     => $alertEntity,
        alert_label      => $alertLabel,
        slots            => \@slots,
        has_overrides    => $hasOverrides,
    };
}

sub describeOverrides {
    my ($getter) = @_;
    return 'Using Global Defaults' unless ref($getter) eq 'CODE';

    my @parts;

    my $pFont = _trim($getter->('player_font_name'));
    if ($pFont ne '') {
        push @parts, 'Font (' . sanitizeFontName($pFont) . ')';
    }

    my $pBg = _trim($getter->('player_background_style'));
    if ($pBg ne '') {
        push @parts, 'Background (' . sanitizeBackgroundStyle($pBg) . ')';
    }

    my $pWeatherSize = _trim($getter->('player_weather_size'));
    if ($pWeatherSize ne '') {
        push @parts, 'Weather size (' . sanitizeWeatherSize($pWeatherSize) . ')';
    }

    my @labelParts;
    my $pLabelSize = _trim($getter->('player_label_size'));
    if ($pLabelSize ne '') {
        push @labelParts, sanitizeLabelSize($pLabelSize);
    }
    my $pLabelBold = _trim($getter->('player_label_bold'));
    if (defined $pLabelBold && $pLabelBold ne '') {
        push @labelParts, sanitizeBoolFlag($pLabelBold) eq '1' ? 'bold' : 'regular';
    }
    if (@labelParts) {
        push @parts, 'Label (' . join(', ', @labelParts) . ')';
    }

    my $pValueSize = _trim($getter->('player_value_size'));
    if ($pValueSize ne '') {
        push @parts, 'Value size (' . sanitizeScaleSize($pValueSize) . ')';
    }

    my $pClockSize = _trim($getter->('player_clock_size'));
    if ($pClockSize ne '') {
        push @parts, 'Clock size (' . sanitizeScaleSize($pClockSize) . ')';
    }

    my $hasCustomColor = 0;
    for my $ckey (qw(clock_color value_color label_color unit_color)) {
        if (sanitizeHexColor($getter->("player_$ckey")) ne '') {
            $hasCustomColor = 1;
            last;
        }
    }
    if ($hasCustomColor) {
        push @parts, 'Colors (custom)';
    }

    my $pWeather = _trim($getter->('player_weather_entity'));
    if (isHiddenOverride($pWeather)) {
        push @parts, 'Weather (hidden)';
    } elsif ($pWeather ne '') {
        push @parts, 'Weather (custom)';
    }

    my $pAlert = _trim($getter->('player_alert_entity'));
    if (isHiddenOverride($pAlert)) {
        push @parts, 'Alert (hidden)';
    } elsif ($pAlert ne '') {
        my $lbl = _trim($getter->('player_alert_label'));
        push @parts, 'Alert (' . ($lbl ne '' ? $lbl : 'custom') . ')';
    }

    for my $i (1 .. 4) {
        my $pEntity = _trim($getter->("player_sensor${i}_entity"));
        if (isHiddenOverride($pEntity)) {
            push @parts, "Sensor $i (hidden)";
        } elsif ($pEntity ne '') {
            my $lbl = _trim($getter->("player_sensor${i}_label"));
            push @parts, "Sensor $i (" . ($lbl ne '' ? $lbl : $pEntity) . ')';
        }
    }

    return @parts ? join(', ', @parts) : 'Using Global Defaults';
}

sub describeClientOverrides {
    my ($prefObj, $client) = @_;
    return 'Using Global Defaults' unless $client && $prefObj && $prefObj->can('client');

    my $cprefs = $prefObj->client($client);
    return 'Using Global Defaults' unless $cprefs;

    return describeOverrides(sub {
        my ($key) = @_;
        return $cprefs->get($key);
    });
}

sub isValidEntityId {
    my ($entityId) = @_;
    $entityId = _trim($entityId);
    return ($entityId =~ /^[a-zA-Z0-9_]+\.[a-zA-Z0-9_]+$/) ? 1 : 0;
}

sub isNumericValue {
    my ($raw) = @_;
    return 0 unless defined $raw;
    $raw = _trim($raw);
    return ($raw =~ /^[+-]?(?:\d+\.?\d*|\.\d+)$/) ? 1 : 0;
}

sub isTextualSensorState {
    my ($stateData) = @_;
    return 0 unless ref($stateData) && defined $stateData->{state};
    my $raw = _trim($stateData->{state});
    my $lc  = lc($raw);
    return 0 if $raw eq '' || $lc eq 'unknown' || $lc eq 'unavailable';
    return isNumericValue($raw) ? 0 : 1;
}

sub translateSensorFallback {
    my ($stateData) = @_;
    return '--' unless ref($stateData) && defined $stateData->{state};

    my $raw = _trim($stateData->{state});
    my $lc  = lc($raw);
    return '--' if $raw eq '' || $lc eq 'unknown' || $lc eq 'unavailable';

    my $deviceClass = (ref($stateData->{attributes}) && defined $stateData->{attributes}->{device_class})
        ? lc(_trim($stateData->{attributes}->{device_class}))
        : '';

    if ($deviceClass ne '' && exists $BINARY_DEVICE_CLASS_MAP{$deviceClass}) {
        if ($lc eq 'on' || $lc eq 'true') {
            return $BINARY_DEVICE_CLASS_MAP{$deviceClass}[0];
        } elsif ($lc eq 'off' || $lc eq 'false') {
            return $BINARY_DEVICE_CLASS_MAP{$deviceClass}[1];
        }
    }

    if (exists $DOMAIN_STATE_MAP{$lc}) {
        return $DOMAIN_STATE_MAP{$lc};
    }

    return ucfirst($raw);
}

sub buildStateTranslatedTemplate {
    my ($entityIds) = @_;
    return '' unless ref($entityIds) eq 'ARRAY' && @$entityIds;

    my @calls;
    for my $id (@$entityIds) {
        next unless isValidEntityId($id);
        my $clean = lc(_trim($id));
        push @calls, "state_translated('$clean')";
    }
    return '' unless @calls;

    return '{{ [' . join(', ', @calls) . '] | tojson }}';
}

sub parseStateTranslatedResponse {
    my ($content, $expectedCount) = @_;
    return undef unless defined $content && $expectedCount && $expectedCount > 0;

    my $arr = eval { decode_json($content) };
    return undef if $@ || ref($arr) ne 'ARRAY';
    return undef unless scalar(@$arr) == $expectedCount;

    return $arr;
}

sub formatSensorState {
    my ($stateData, $slot, $translatedText) = @_;
    my $label = _trim($slot->{label});
    my @slotMeta = (defined $slot->{slot} && $slot->{slot} ne '') ? (slot => int($slot->{slot})) : ();

    if (!ref($stateData) || !defined $stateData->{state}) {
        return {
            @slotMeta,
            label => $label,
            value => '--',
            unit  => _trim($slot->{unit}),
            ok    => 0,
        };
    }

    my $raw = _trim($stateData->{state});
    my $lc  = lc($raw);
    if ($raw eq '' || $lc eq 'unknown' || $lc eq 'unavailable') {
        return {
            @slotMeta,
            label => $label,
            value => '--',
            unit  => _trim($slot->{unit}),
            ok    => 0,
        };
    }

    if (isNumericValue($raw)) {
        my $unit = _trim($slot->{unit});
        if ($unit eq '' && ref($stateData->{attributes}) && defined $stateData->{attributes}->{unit_of_measurement}) {
            $unit = _trim($stateData->{attributes}->{unit_of_measurement});
        }

        my $value = $raw;
        my $dec   = _trim($slot->{decimals});
        if ($dec =~ /^\d+$/) {
            my $d = int($dec);
            $d = 4 if $d > 4;
            $value = sprintf("%.${d}f", $raw + 0);
        }

        return {
            @slotMeta,
            label => $label,
            value => $value,
            unit  => $unit,
            ok    => 1,
        };
    }

    # Textual / categorical state (binary_sensor, lock, cover, person, etc.)
    my $unit  = _trim($slot->{unit});
    my $value = '';
    if (defined $translatedText && _trim($translatedText) ne '') {
        my $t   = _trim($translatedText);
        my $tlc = lc($t);
        if ($tlc eq 'unknown' || $tlc eq 'unavailable') {
            $value = translateSensorFallback($stateData);
        } elsif (($lc eq 'on' || $lc eq 'off') && $tlc eq $lc
            && ref($stateData->{attributes}) && defined $stateData->{attributes}->{device_class})
        {
            $value = translateSensorFallback($stateData);
        } else {
            $value = $t;
        }
    } else {
        $value = translateSensorFallback($stateData);
    }

    return {
        @slotMeta,
        label => $label,
        value => $value,
        unit  => $unit,
        ok    => 1,
    };
}

sub formatAlertState {
    my ($stateData, $prefixLabel) = @_;
    $prefixLabel = _trim($prefixLabel);

    if (!ref($stateData) || !defined $stateData->{state}) {
        return { active => 0, text => '' };
    }

    my $raw = _trim($stateData->{state});
    my $lc  = lc($raw);
    if ($INACTIVE_ALERT_STATES{$lc}) {
        return { active => 0, text => '' };
    }

    my $text;
    if ($lc eq 'on' || $lc eq 'open' || $lc eq 'true' || $lc eq 'detected') {
        my $friendly = (ref($stateData->{attributes}) && defined $stateData->{attributes}->{friendly_name})
            ? _trim($stateData->{attributes}->{friendly_name})
            : '';
        if ($prefixLabel ne '') {
            $text = $prefixLabel;
        } elsif ($friendly ne '') {
            $text = "$friendly: Open";
        } else {
            $text = 'Alert';
        }
    } else {
        $text = ($prefixLabel ne '') ? "$prefixLabel: $raw" : $raw;
    }

    return { active => 1, text => $text };
}

sub formatWeatherIcon {
    my ($stateData) = @_;
    return '' unless ref($stateData) && defined $stateData->{state};
    my $lc = lc(_trim($stateData->{state}));
    return $WEATHER_ICON_MAP{$lc} || '';
}

sub getPlayerAlarmInfo {
    my ($client) = @_;
    return { alarm_active => 0, alarm_time => '' } unless $client;

    my $nextAlarm = eval {
        require Slim::Utils::Alarm;
        Slim::Utils::Alarm->getNextAlarm($client);
    };
    return { alarm_active => 0, alarm_time => '' } unless $nextAlarm;

    my $timeStr = '';
    # Use read-only nextDue() — NEVER call findNextTime(), which mutates
    # $alarm->{_nextDue} (and with undef $baseTime corrupts it to 1970).
    my $epoch = eval { $nextAlarm->nextDue() };
    if (defined $epoch && $epoch > 0) {
        $timeStr = strftime('%H:%M', localtime($epoch));
    } elsif (eval { defined $nextAlarm->time() }) {
        my $secs = $nextAlarm->time();
        my $h = int($secs / 3600) % 24;
        my $m = int(($secs % 3600) / 60);
        $timeStr = sprintf('%02d:%02d', $h, $m);
    }

    return {
        alarm_active => 1,
        alarm_time   => $timeStr,
    };
}

sub handleRefreshRequest {
    my ($request) = @_;
    if ($request->isNotCommand([['hascreensaver'], ['refresh']])) {
        $request->setStatusBadDispatch();
        return;
    }

    # Broadcast a stateless refresh notification to subscribed players
    Slim::Control::Request::notifyFromArray($request->client(), ['hascreensaver', 'refresh']);
    $request->addResult('status', 'ok');
    $request->setStatusDone();
}

sub _populateSensorsResponse {
    my ($request, $cfg, $alarmInfo, $weatherIcon, $alertRes, $results, $mode) = @_;

    $request->addResult('poll_interval',    $cfg->{poll_interval});
    $request->addResult('font_name',        $cfg->{font_name});
    $request->addResult('background_style', $cfg->{background_style});
    $request->addResult('weather_size',     $cfg->{weather_size});
    $request->addResult('label_size',       $cfg->{label_size});
    $request->addResult('label_bold',       $cfg->{label_bold});
    $request->addResult('value_size',       $cfg->{value_size});
    $request->addResult('clock_size',       $cfg->{clock_size});
    $request->addResult('clock_color',      $cfg->{clock_color});
    $request->addResult('value_color',      $cfg->{value_color});
    $request->addResult('label_color',      $cfg->{label_color});
    $request->addResult('unit_color',       $cfg->{unit_color});
    $request->addResult('alarm_active',     $alarmInfo->{alarm_active});
    $request->addResult('alarm_time',       $alarmInfo->{alarm_time});
    $request->addResult('weather_icon',     $weatherIcon);
    $request->addResult('alert_active',     $alertRes->{active});
    $request->addResult('alert_text',       $alertRes->{text});
    $request->addResult('sensors_loop',     $results);
    $request->addResult('mode',             $mode);
    $request->addResult('config_scope',     $cfg->{has_overrides} ? 'player' : 'default');
    $request->setStatusDone();
}

sub handleSensorsRequest {
    my ($request) = @_;

    if ($request->isNotQuery([['hascreensaver'], ['sensors']])) {
        $request->setStatusBadDispatch();
        return;
    }

    my $client    = $request->client();
    my $cfg       = resolveEffectiveConfig($prefs, $client);
    my $alarmInfo = getPlayerAlarmInfo($client);

    my ($baseUrl, $token, $mode) = resolveHAConfig($prefs, \%ENV);

    my @slots         = @{ $cfg->{slots} };
    my $weatherEntity = $cfg->{weather_entity};
    my $alertEntity   = $cfg->{alert_entity};
    my $alertLabel    = $cfg->{alert_label};

    my $totalFetches = scalar(@slots)
        + ($weatherEntity ne '' ? 1 : 0)
        + ($alertEntity   ne '' ? 1 : 0);

    if ($totalFetches == 0 || $mode eq 'unconfigured') {
        my @fallbackSensors = map { formatSensorState(undef, $_) } @slots;
        _populateSensorsResponse($request, $cfg, $alarmInfo, '', { active => 0, text => '' }, \@fallbackSensors, $mode);
        return;
    }

    $request->setStatusProcessing();

    my @results     = map { formatSensorState(undef, $_) } @slots;
    my @slotStates  = (undef) x scalar(@slots);
    my $weatherIcon = '';
    my $alertRes    = { active => 0, text => '' };
    my $remaining   = $totalFetches;

    my @headers = (
        'Accept'        => 'application/json',
        'Cache-Control' => 'no-cache',
    );
    if ($token ne '') {
        push @headers, ('Authorization' => "Bearer $token");
    }

    my $finishOne = sub {
        $remaining--;
        return if $remaining > 0;

        my @textualSlots = grep {
            isTextualSensorState($slotStates[$_->{index}]) && isValidEntityId($_->{entity})
        } @slots;

        if (!@textualSlots) {
            _populateSensorsResponse($request, $cfg, $alarmInfo, $weatherIcon, $alertRes, \@results, $mode);
            return;
        }

        my $template = buildStateTranslatedTemplate([ map { $_->{entity} } @textualSlots ]);
        if ($template eq '') {
            _populateSensorsResponse($request, $cfg, $alarmInfo, $weatherIcon, $alertRes, \@results, $mode);
            return;
        }

        my $tmplUrl  = $baseUrl . '/api/template';
        my $postBody = encode_json({ template => $template });

        my $tmplHttp = Slim::Networking::SimpleAsyncHTTP->new(
            sub {
                my $resp = shift;
                my $translated = parseStateTranslatedResponse($resp->content, scalar(@textualSlots));
                if ($translated) {
                    for my $k (0 .. $#textualSlots) {
                        my $s = $textualSlots[$k];
                        $results[$s->{index}] = formatSensorState(
                            $slotStates[$s->{index}],
                            $s,
                            $translated->[$k]
                        );
                    }
                } else {
                    $log->warn('Invalid JSON from Home Assistant /api/template; using fallback labels');
                }
                _populateSensorsResponse($request, $cfg, $alarmInfo, $weatherIcon, $alertRes, \@results, $mode);
            },
            sub {
                my ($httpObj, $err) = @_;
                $log->warn("HA /api/template failed ($err); using fallback labels");
                _populateSensorsResponse($request, $cfg, $alarmInfo, $weatherIcon, $alertRes, \@results, $mode);
            },
            {
                cache   => 0,
                timeout => 5,
            }
        );

        $tmplHttp->post($tmplUrl, 'Content-Type' => 'application/json', @headers, $postBody);
    };

    for my $slot (@slots) {
        my $idx = $slot->{index};
        my $url = $baseUrl . '/api/states/' . $slot->{entity};

        my $http = Slim::Networking::SimpleAsyncHTTP->new(
            sub {
                my $resp = shift;
                my $data = eval { decode_json($resp->content) };
                if ($@ || !ref($data)) {
                    $log->warn("Invalid JSON from Home Assistant for $slot->{entity}");
                    $slotStates[$idx] = undef;
                    $results[$idx] = formatSensorState(undef, $slot);
                } else {
                    $slotStates[$idx] = $data;
                    $results[$idx] = formatSensorState($data, $slot);
                }
                $finishOne->();
            },
            sub {
                my ($httpObj, $err) = @_;
                $log->warn("HA fetch failed for $slot->{entity}: $err");
                $slotStates[$idx] = undef;
                $results[$idx] = formatSensorState(undef, $slot);
                $finishOne->();
            },
            {
                cache   => 0,
                timeout => 5,
            }
        );

        $http->get($url, @headers);
    }

    if ($weatherEntity ne '') {
        my $url = $baseUrl . '/api/states/' . $weatherEntity;

        my $http = Slim::Networking::SimpleAsyncHTTP->new(
            sub {
                my $resp = shift;
                my $data = eval { decode_json($resp->content) };
                if ($@ || !ref($data)) {
                    $log->warn("Invalid JSON from Home Assistant for weather $weatherEntity");
                    $weatherIcon = '';
                } else {
                    $weatherIcon = formatWeatherIcon($data);
                }
                $finishOne->();
            },
            sub {
                my ($httpObj, $err) = @_;
                $log->warn("HA weather fetch failed for $weatherEntity: $err");
                $weatherIcon = '';
                $finishOne->();
            },
            {
                cache   => 0,
                timeout => 5,
            }
        );

        $http->get($url, @headers);
    }

    if ($alertEntity ne '') {
        my $url = $baseUrl . '/api/states/' . $alertEntity;

        my $http = Slim::Networking::SimpleAsyncHTTP->new(
            sub {
                my $resp = shift;
                my $data = eval { decode_json($resp->content) };
                if ($@ || !ref($data)) {
                    $log->warn("Invalid JSON from Home Assistant for alert $alertEntity");
                    $alertRes = { active => 0, text => '' };
                } else {
                    $alertRes = formatAlertState($data, $alertLabel);
                }
                $finishOne->();
            },
            sub {
                my ($httpObj, $err) = @_;
                $log->warn("HA alert fetch failed for $alertEntity: $err");
                $alertRes = { active => 0, text => '' };
                $finishOne->();
            },
            {
                cache   => 0,
                timeout => 5,
            }
        );

        $http->get($url, @headers);
    }
}

sub _appletZipPath {
    return catfile(dirname(__FILE__), 'AppletDist', 'HAScreenSaver.zip');
}

sub _appletZipSha1 {
    my $zipPath = _appletZipPath();
    return undef unless -r $zipPath;

    open my $fh, '<:raw', $zipPath or return undef;
    local $/;
    my $bytes = <$fh>;
    close $fh;

    return sha1_hex($bytes);
}

sub getJiveExtensions {
    my ($args) = @_;
    my $cb = $args->{cb};
    my $pt = $args->{pt} || [];

    my @res;
    my $type   = $args->{type}   || '';
    my $target = $args->{target} || '';

    if ($type eq 'applet' && ($target eq '' || $target =~ /^(?:baby|fab4|jive|squeezeplay|jivelite)$/i)) {
        my $sha1 = _appletZipSha1();
        if (defined $sha1) {
            my $serverUrl = eval {
                require Slim::Utils::Network;
                Slim::Utils::Network::serverURL();
            } || 'http://localhost:9000';
            $serverUrl =~ s{/+$}{};

            push @res, {
                name    => 'HAScreenSaver',
                title   => 'Home Assistant Clock',
                desc    => 'Dark-shaded digital clock screensaver for Squeezebox Radio, Squeezebox Controller, Squeezebox Touch, and Jivelite with weather icon, up to 4 live Home Assistant sensors, subtle alarm indicator, and optional door/alert banner. Zero long-term caching.',
                creator => 'Nornode',
                link    => 'https://github.com/Nornode/lms-ha-screensaver',
                version => $VERSION,
                url     => $serverUrl . '/plugins/HAScreenSaver/HAScreenSaver.zip',
                relurl  => '/plugins/HAScreenSaver/HAScreenSaver.zip',
                sha     => $sha1,
            };
        }
    }

    if (ref($cb) eq 'CODE') {
        $cb->(@$pt, \@res);
    }

    return \@res;
}

sub buildRepoXml {
    my ($hostHeader, $version, $sha1) = @_;
    $hostHeader ||= 'localhost:9000';
    $version    ||= $VERSION;
    $sha1       ||= '';

    my $zipUrl = "http://${hostHeader}/plugins/HAScreenSaver/HAScreenSaver.zip";

    return <<"XML";
<?xml version="1.0" encoding="UTF-8"?>
<extensions>
  <applets>
    <applet name="HAScreenSaver"
            creator="Nornode"
            minTarget="7.7"
            maxTarget="*"
            target="baby|fab4|jive|squeezeplay|jivelite"
            version="$version"
            url="$zipUrl"
            sha="$sha1">
      <title lang="EN">Home Assistant Clock</title>
      <desc lang="EN">Clear digital clock screensaver for Squeezebox Radio, Squeezebox Controller, Squeezebox Touch, and Jivelite with alarm indicator, optional door/alert banner, and up to 4 live Home Assistant sensors.</desc>
    </applet>
  </applets>
</extensions>
XML
}

sub handleRepoXml {
    my ($client, $params, $callback, $httpClient, $response) = @_;

    my $zipPath = _appletZipPath();
    if (!-r $zipPath) {
        $response->code(404);
        $response->header('Content-Type' => 'text/plain; charset=utf-8');
        my $msg = "HAScreenSaver.zip not found in AppletDist. Run scripts/build.sh first.\n";
        return \$msg;
    }

    open my $fh, '<:raw', $zipPath or do {
        $response->code(500);
        my $msg = "Failed to read HAScreenSaver.zip\n";
        return \$msg;
    };
    local $/;
    my $bytes = <$fh>;
    close $fh;

    my $sha1 = sha1_hex($bytes);
    my $host = $params->{host} || '';
    if (!$host && $response && $response->request && $response->request->header('Host')) {
        $host = $response->request->header('Host');
    }
    $host ||= 'localhost:9000';

    my $xml = buildRepoXml($host, $VERSION, $sha1);
    $response->code(200);
    $response->header('Content-Type'  => 'application/xml; charset=utf-8');
    $response->header('Cache-Control' => 'no-cache');
    return \$xml;
}

sub handleAppletZip {
    my ($client, $params, $callback, $httpClient, $response) = @_;

    my $zipPath = _appletZipPath();
    if (!-r $zipPath) {
        $response->code(404);
        $response->header('Content-Type' => 'text/plain; charset=utf-8');
        my $msg = "HAScreenSaver.zip not found.\n";
        return \$msg;
    }

    open my $fh, '<:raw', $zipPath or do {
        $response->code(500);
        my $msg = "Failed to open HAScreenSaver.zip\n";
        return \$msg;
    };
    local $/;
    my $bytes = <$fh>;
    close $fh;

    $response->code(200);
    $response->header('Content-Type'  => 'application/zip');
    $response->header('Cache-Control' => 'no-cache');
    return \$bytes;
}

sub _trim {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}

1;
