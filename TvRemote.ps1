# TCL TV Remote - desktop app. Start it with "TV Remote.vbs" (no console window) or `tv gui`.
# -Snapshot <png> renders the window to an image after it has loaded, then closes (for testing).
# -WindowStateFile <json> (testing) reads the window placement from that file and never saves it.
# -DemoAddress <ip:port> (screenshots) shows that address instead of the real one in the snapshot.
param([string]$Snapshot, [int]$SnapshotTab = 0, [string]$SnapshotAction, [string]$WindowStateFile, [string]$DemoAddress, [int]$SnapshotDelay = 12)
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$ErrorLogPath = Join-Path $PSScriptRoot 'TvRemote-error.log'

try {
. (Join-Path $PSScriptRoot 'TvRemoteLib.ps1')
$LibPath = Join-Path $PSScriptRoot 'TvRemoteLib.ps1'

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="TCL TV Remote" Width="1080" Height="880" MinWidth="900" MinHeight="560"
        WindowStartupLocation="Manual" Background="#111318" Foreground="#E6E8EB"
        FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#242932"/>
      <Setter Property="Foreground" Value="#E6E8EB"/>
      <Setter Property="BorderBrush" Value="#2E343F"/>
      <Setter Property="Padding" Value="12,7"/>
      <Setter Property="Margin" Value="3"/>
      <Setter Property="MinHeight" Value="34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#5B6575"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#3B82F6"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#2563EB"/><Setter Property="BorderBrush" Value="#3B82F6"/>
    </Style>
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#4C1D1D"/><Setter Property="BorderBrush" Value="#7F1D1D"/>
    </Style>
    <Style x:Key="Ok" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Width" Value="80"/><Setter Property="Height" Value="80"/><Setter Property="Background" Value="#2563EB"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="#3B82F6" BorderThickness="1" CornerRadius="40">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#93C5FD"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#1D4ED8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Glyph" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="16"/>
      <Setter Property="HorizontalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Cap" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11"/><Setter Property="Foreground" Value="#AEB6C2"/>
      <Setter Property="HorizontalAlignment" Value="Center"/><Setter Property="Margin" Value="0,3,0,0"/>
    </Style>
    <Style x:Key="H" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="3,16,0,6"/>
    </Style>
    <Style x:Key="Hint" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12"/><Setter Property="Foreground" Value="#8B93A1"/>
      <Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Margin" Value="3,2,3,4"/>
    </Style>
    <Style x:Key="Panel" TargetType="Border">
      <Setter Property="Background" Value="#1A1D23"/><Setter Property="CornerRadius" Value="12"/><Setter Property="Padding" Value="14"/>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#0F1115"/><Setter Property="Foreground" Value="#E6E8EB"/>
      <Setter Property="BorderBrush" Value="#2E343F"/><Setter Property="Padding" Value="8,6"/>
      <Setter Property="Margin" Value="3"/><Setter Property="CaretBrush" Value="#E6E8EB"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E6E8EB"/><Setter Property="Margin" Value="6,3"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="#E6E8EB"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="#E6E8EB"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" Background="#242932" BorderBrush="#2E343F" BorderThickness="1" CornerRadius="8" Padding="10,8" Margin="3">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#5B6575"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#1E3A8A"/><Setter TargetName="Bd" Property="BorderBrush" Value="#3B82F6"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TabControl">
      <Setter Property="Background" Value="#1A1D23"/><Setter Property="BorderBrush" Value="#1A1D23"/><Setter Property="Padding" Value="16,8,16,16"/>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#8B93A1"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="Bd" Background="Transparent" Padding="14,9" Margin="0,0,2,0" CornerRadius="10,10,0,0">
              <ContentPresenter ContentSource="Header" HorizontalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#E6E8EB"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#1A1D23"/><Setter Property="Foreground" Value="#E6E8EB"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Margin="16">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition x:Name="LogRow" Height="120"/>
    </Grid.RowDefinitions>

    <!-- Header -->
    <Grid Grid.Row="0" Margin="0,0,0,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Image x:Name="Logo" Width="36" Height="36" Margin="0,0,12,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="TCL TV Remote" FontSize="20" FontWeight="SemiBold"/>
          <TextBlock x:Name="SubTitle" Text="Android TV remote for Windows" FontSize="12" Foreground="#8B93A1"/>
        </StackPanel>
      </StackPanel>
      <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
        <Ellipse x:Name="StatusDot" Width="10" Height="10" Fill="#6B7280" Margin="0,0,8,0" VerticalAlignment="Center"/>
        <TextBlock x:Name="StatusText" Text="Checking..." Width="100" VerticalAlignment="Center" Foreground="#AEB6C2"/>
        <Button Tag="a:wake" ToolTip="Turn the TV on from standby (Wake-on-LAN). The TV only wakes when you press this.">
          <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE7E8;" Margin="0,0,8,0"/><TextBlock Text="Turn on"/></StackPanel>
        </Button>
        <Button Tag="a:reboot" Padding="9,7" ToolTip="Restart the TV (asks first)">
          <TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE72C;"/>
        </Button>
        <TextBox x:Name="DeviceBox" Width="170"/>
        <Button Tag="a:connect" Content="Connect"/>
        <Button Tag="a:mirror" Style="{StaticResource Accent}" Margin="10,3,3,3">
          <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Glyph}" Text="&#xE7F4;" Margin="0,0,8,0"/><TextBlock Text="Mirror on PC"/></StackPanel>
        </Button>
      </StackPanel>
    </Grid>

    <Grid Grid.Row="1">
      <Grid.ColumnDefinitions><ColumnDefinition Width="300"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

      <!-- Remote -->
      <Border Style="{StaticResource Panel}">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
        <StackPanel>
          <UniformGrid Columns="3">
            <Button Tag="k:power" Style="{StaticResource Danger}"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE7E8;"/><TextBlock Style="{StaticResource Cap}" Text="Power"/></StackPanel></Button>
            <Button Tag="k:input"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE8AB;"/><TextBlock Style="{StaticResource Cap}" Text="Input"/></StackPanel></Button>
            <Button Tag="k:tclsettings"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE713;"/><TextBlock Style="{StaticResource Cap}" Text="Settings"/></StackPanel></Button>
          </UniformGrid>

          <Grid HorizontalAlignment="Center" Margin="0,10,0,8">
            <Grid.RowDefinitions><RowDefinition Height="54"/><RowDefinition Height="88"/><RowDefinition Height="54"/></Grid.RowDefinitions>
            <Grid.ColumnDefinitions><ColumnDefinition Width="70"/><ColumnDefinition Width="88"/><ColumnDefinition Width="70"/></Grid.ColumnDefinitions>
            <Button Grid.Row="0" Grid.Column="1" Tag="h:up"><TextBlock Style="{StaticResource Glyph}" FontSize="20" Text="&#xE70E;"/></Button>
            <Button Grid.Row="1" Grid.Column="0" Tag="h:left"><TextBlock Style="{StaticResource Glyph}" FontSize="20" Text="&#xE76B;"/></Button>
            <Button Grid.Row="1" Grid.Column="1" Tag="k:ok" Style="{StaticResource Ok}"><TextBlock Text="OK" FontSize="18" FontWeight="SemiBold"/></Button>
            <Button Grid.Row="1" Grid.Column="2" Tag="h:right"><TextBlock Style="{StaticResource Glyph}" FontSize="20" Text="&#xE76C;"/></Button>
            <Button Grid.Row="2" Grid.Column="1" Tag="h:down"><TextBlock Style="{StaticResource Glyph}" FontSize="20" Text="&#xE70D;"/></Button>
          </Grid>

          <UniformGrid Columns="3">
            <Button Tag="k:back"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE72B;"/><TextBlock Style="{StaticResource Cap}" Text="Back"/></StackPanel></Button>
            <Button Tag="k:home"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE80F;"/><TextBlock Style="{StaticResource Cap}" Text="Home"/></StackPanel></Button>
            <Button Tag="k:menu"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE700;"/><TextBlock Style="{StaticResource Cap}" Text="Menu"/></StackPanel></Button>
            <Button Tag="h:voldown"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE993;"/><TextBlock Style="{StaticResource Cap}" Text="Vol -"/></StackPanel></Button>
            <Button Tag="k:mute"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE74F;"/><TextBlock Style="{StaticResource Cap}" Text="Mute"/></StackPanel></Button>
            <Button Tag="h:volup"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE995;"/><TextBlock Style="{StaticResource Cap}" Text="Vol +"/></StackPanel></Button>
            <Button Tag="h:chdown"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE74B;"/><TextBlock Style="{StaticResource Cap}" Text="Ch -"/></StackPanel></Button>
            <Button Tag="k:exit"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE711;"/><TextBlock Style="{StaticResource Cap}" Text="Exit"/></StackPanel></Button>
            <Button Tag="h:chup"><StackPanel><TextBlock Style="{StaticResource Glyph}" Text="&#xE74A;"/><TextBlock Style="{StaticResource Cap}" Text="Ch +"/></StackPanel></Button>
          </UniformGrid>

          <UniformGrid Columns="6" Margin="0,8,0,0">
            <Button Tag="k:prev" Padding="2,7"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE892;"/></Button>
            <Button Tag="h:rewind" Padding="2,7"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xEB9E;"/></Button>
            <Button Tag="k:play" Padding="2,7"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE768;"/></Button>
            <Button Tag="k:pause" Padding="2,7"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE769;"/></Button>
            <Button Tag="h:ff" Padding="2,7"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xEB9D;"/></Button>
            <Button Tag="k:next" Padding="2,7"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE893;"/></Button>
          </UniformGrid>

          <UniformGrid Columns="4" Margin="0,4,0,0">
            <Button Tag="k:red" Background="#B91C1C" MinHeight="14" Padding="0,5"/>
            <Button Tag="k:green" Background="#15803D" MinHeight="14" Padding="0,5"/>
            <Button Tag="k:yellow" Background="#CA8A04" MinHeight="14" Padding="0,5"/>
            <Button Tag="k:blue" Background="#1D4ED8" MinHeight="14" Padding="0,5"/>
          </UniformGrid>

          <UniformGrid x:Name="QuickLaunch" Columns="2" Margin="0,6,0,0"/>

          <TextBlock Style="{StaticResource Hint}" Margin="3,10,3,0"
                     Text="Hold rewind/fast-forward, arrows, volume or channel to keep going. Keyboard: arrows, Enter OK, Esc Back, H Home, M Menu, +/- volume, Space play/pause, Ctrl+1-4 quick launch."/>
        </StackPanel>
        </ScrollViewer>
      </Border>

      <!-- Tabs -->
      <TabControl Grid.Column="2" x:Name="Tabs">

        <TabItem Header="Apps">
          <DockPanel>
            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,4,0,6">
              <Button Tag="a:apps"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Glyph}" FontSize="13" Text="&#xE72C;" Margin="0,0,6,0"/><TextBlock Text="Refresh"/></StackPanel></Button>
              <Button Tag="a:now" Content="What's on screen?"/>
              <TextBlock x:Name="NowText" VerticalAlignment="Center" Margin="10,0" Foreground="#AEB6C2"/>
            </StackPanel>
            <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" Margin="0,6,0,0">
              <Button Tag="a:app-open" Style="{StaticResource Accent}" Content="Open on TV"/>
              <Button Tag="a:app-stop" Content="Force stop"/>
              <Button Tag="a:fav-pin" Content="Pin to quick launch"/>
              <TextBlock Style="{StaticResource Hint}" VerticalAlignment="Center" Text="Double-click an app to open it."/>
            </StackPanel>
            <ListBox x:Name="AppList" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
              <ListBox.ItemTemplate>
                <DataTemplate>
                  <StackPanel Width="160">
                    <TextBlock Text="{Binding Name}" FontWeight="SemiBold" FontSize="14" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Package}" Foreground="#8B93A1" FontSize="11" TextTrimming="CharacterEllipsis"/>
                  </StackPanel>
                </DataTemplate>
              </ListBox.ItemTemplate>
            </ListBox>
          </DockPanel>
        </TabItem>

        <TabItem Header="Type &amp; Cast">
          <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="Type on the TV"/>
            <TextBlock Style="{StaticResource Hint}" Text="Select a search box or text field on the TV first. Plain letters, numbers and symbols only. For other characters, mirror the TV and paste with Alt+V."/>
            <DockPanel>
              <Button DockPanel.Dock="Right" Tag="a:type" Style="{StaticResource Accent}" Content="Send text"/>
              <CheckBox DockPanel.Dock="Right" x:Name="EnterAfter" Content="Press Enter after" IsChecked="True"/>
              <TextBox x:Name="TypeBox"/>
            </DockPanel>

            <TextBlock Style="{StaticResource H}" Text="Open a link on the TV"/>
            <TextBlock Style="{StaticResource Hint}" Text="YouTube links play in the YouTube app. Other links open in the TV's browser."/>
            <DockPanel>
              <Button DockPanel.Dock="Right" Tag="a:url" Style="{StaticResource Accent}" Content="Open on TV"/>
              <TextBox x:Name="UrlBox"/>
            </DockPanel>

            <TextBlock Style="{StaticResource H}" Text="Play a file from this PC"/>
            <TextBlock Style="{StaticResource Hint}" Text="Copies the file to the TV's Download folder. Videos and music play in VLC; photos open in the photo viewer."/>
            <DockPanel>
              <Button DockPanel.Dock="Right" Tag="a:push" Content="Copy only"/>
              <Button DockPanel.Dock="Right" Tag="a:play" Style="{StaticResource Accent}" Content="Play on TV"/>
              <Button DockPanel.Dock="Right" Tag="a:browse" Content="Browse..."/>
              <TextBox x:Name="FileBox"/>
            </DockPanel>
          </StackPanel>
          </ScrollViewer>
        </TabItem>

        <TabItem Header="Screen">
          <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="Mirror the TV on this PC"/>
            <TextBlock Style="{StaticResource Hint}" Text="Opens a live window of the TV screen that you control with the mouse and keyboard (no sound on Android 8). Close the window to stop."/>
            <WrapPanel>
              <Button Tag="a:mirror" Style="{StaticResource Accent}" Content="Mirror"/>
              <Button Tag="a:mirror-off" Content="Mirror with TV panel off"/>
              <Button Tag="a:mirror-rec" Content="Mirror and record"/>
              <Button Tag="a:guide-scrcpy" Content="Mirror shortcuts"/>
            </WrapPanel>

            <TextBlock Style="{StaticResource H}" Text="Capture"/>
            <TextBlock Style="{StaticResource Hint}" Text="Saved to the captures folder next to the app. Menus, the home screen and app screens capture normally. Video shows as black: some TVs (newer TCL sets) only let the PC capture menus, and protected apps block screenshots."/>
            <WrapPanel>
              <Button Tag="a:screenshot" Style="{StaticResource Accent}"><StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE722;" Margin="0,0,8,0"/><TextBlock Text="Screenshot"/></StackPanel></Button>
              <Button Tag="a:record:10" Content="Record 10 s"/>
              <Button Tag="a:record:30" Content="Record 30 s"/>
              <Button Tag="a:record:60" Content="Record 1 min"/>
              <Button Tag="a:record:180" Content="Record 3 min"/>
              <Button Tag="a:captures" Content="Open captures folder"/>
            </WrapPanel>
          </StackPanel>
          </ScrollViewer>
        </TabItem>

        <TabItem Header="Network">
          <DockPanel>
            <StackPanel DockPanel.Dock="Top">
              <WrapPanel Margin="0,4,0,2">
                <Button x:Name="NetToggle" Tag="a:net-toggle" Style="{StaticResource Accent}" Content="Start live monitor"/>
                <Button Tag="a:net-history" Content="History (months)"/>
                <Button Tag="a:net-conns" Content="Connections of selected app"/>
                <TextBlock x:Name="NetStatus" VerticalAlignment="Center" Margin="10,0" Foreground="#8B93A1"/>
              </WrapPanel>
              <TextBlock Style="{StaticResource Hint}" Text="Live: speed per app every 3 s, plus totals since the TV last started. History: Android's own per-app records. Red = uploading more than it downloads."/>
              <Grid Margin="14,8,14,0">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="105"/><ColumnDefinition Width="105"/><ColumnDefinition Width="115"/><ColumnDefinition Width="115"/></Grid.ColumnDefinitions>
                <TextBlock Text="App" Foreground="#8B93A1" FontSize="12"/>
                <TextBlock x:Name="NetH1" Grid.Column="1" TextAlignment="Right" Foreground="#8B93A1" FontSize="12" Text="Down now"/>
                <TextBlock x:Name="NetH2" Grid.Column="2" TextAlignment="Right" Foreground="#8B93A1" FontSize="12" Text="Up now"/>
                <TextBlock x:Name="NetH3" Grid.Column="3" TextAlignment="Right" Foreground="#8B93A1" FontSize="12" Text="Down since boot"/>
                <TextBlock x:Name="NetH4" Grid.Column="4" TextAlignment="Right" Foreground="#8B93A1" FontSize="12" Text="Up since boot"/>
              </Grid>
            </StackPanel>
            <StackPanel DockPanel.Dock="Bottom">
              <TextBlock x:Name="ConnTitle" Style="{StaticResource H}" Text="Connections (double-click an app above to see who it talks to)" Margin="3,8,0,4"/>
              <ListBox x:Name="ConnList" Height="140" HorizontalContentAlignment="Stretch">
                <ListBox.ItemTemplate>
                  <DataTemplate>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="190"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                      <TextBlock Text="{Binding Remote}" FontFamily="Consolas" FontSize="12"/>
                      <TextBlock Grid.Column="1" Text="{Binding Host}" Foreground="#AEB6C2" FontSize="12" TextTrimming="CharacterEllipsis"/>
                    </Grid>
                  </DataTemplate>
                </ListBox.ItemTemplate>
              </ListBox>
            </StackPanel>
            <ListBox x:Name="NetList" HorizontalContentAlignment="Stretch" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate>
                <DataTemplate>
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="105"/><ColumnDefinition Width="105"/><ColumnDefinition Width="115"/><ColumnDefinition Width="115"/></Grid.ColumnDefinitions>
                    <TextBlock Text="{Binding App}" Foreground="{Binding Color}" TextTrimming="CharacterEllipsis" FontWeight="SemiBold"/>
                    <TextBlock Grid.Column="1" Text="{Binding C1}" Foreground="{Binding Color}" TextAlignment="Right"/>
                    <TextBlock Grid.Column="2" Text="{Binding C2}" Foreground="{Binding Color}" TextAlignment="Right"/>
                    <TextBlock Grid.Column="3" Text="{Binding C3}" Foreground="{Binding Color}" TextAlignment="Right"/>
                    <TextBlock Grid.Column="4" Text="{Binding C4}" Foreground="{Binding Color}" TextAlignment="Right"/>
                  </Grid>
                </DataTemplate>
              </ListBox.ItemTemplate>
            </ListBox>
          </DockPanel>
        </TabItem>

        <TabItem Header="Speed">
          <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel>
            <DockPanel Margin="0,8,0,0">
              <Button DockPanel.Dock="Right" Tag="a:health" VerticalAlignment="Top" Content="Refresh"/>
              <TextBlock x:Name="HealthText" FontFamily="Consolas" FontSize="12" Foreground="#C9D1DB" TextWrapping="Wrap" Margin="3" Text="Checking the TV..."/>
            </DockPanel>

            <TextBlock Style="{StaticResource H}" Text="Speed up"/>
            <TextBlock Style="{StaticResource Hint}" Text="Safe to run any time. Nothing here deletes app data or logins."/>
            <WrapPanel>
              <Button Tag="a:optimize-all" Style="{StaticResource Accent}" ToolTip="Free memory, optimize apps, clear caches, fast animations (if still at the default)">
                <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Glyph}" FontSize="14" Text="&#xE945;" Margin="0,0,8,0"/><TextBlock Text="Optimize everything" FontWeight="SemiBold"/></StackPanel>
              </Button>
              <Button Tag="a:boost" Content="Free memory" ToolTip="Closes background apps; the app on screen is not touched"/>
              <Button Tag="a:optimize" Content="Optimize apps" ToolTip="Compiles apps Android hasn't optimized since their last update"/>
              <Button Tag="a:clean" Content="Clear app caches" ToolTip="Frees storage; apps keep their data and logins"/>
            </WrapPanel>
            <TextBlock Style="{StaticResource Hint}" Text="Optimize everything = free memory + optimize apps + clear caches + fast animations. Free memory closes background apps (they reopen a little slower next time). Optimize apps compiles apps after updates, as Android's overnight maintenance would (about a minute per app; the TV stays usable)."/>

            <DockPanel Margin="0,16,0,6">
              <Button DockPanel.Dock="Right" Tag="a:mem-refresh" Content="Refresh"/>
              <Button DockPanel.Dock="Right" Tag="a:mem-close" Style="{StaticResource Danger}" Content="Close selected app"/>
              <TextBlock x:Name="MemTitle" Style="{StaticResource H}" Margin="3,0,0,0" VerticalAlignment="Center" Text="Apps using memory"/>
            </DockPanel>
            <Grid Margin="14,0,14,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="80"/><ColumnDefinition Width="170"/></Grid.ColumnDefinitions>
              <TextBlock Text="App / process" Foreground="#8B93A1" FontSize="12"/>
              <TextBlock Grid.Column="1" Text="Memory" TextAlignment="Right" Foreground="#8B93A1" FontSize="12"/>
              <TextBlock Grid.Column="2" Text="State" Margin="16,0,0,0" Foreground="#8B93A1" FontSize="12"/>
            </Grid>
            <ListBox x:Name="MemList" Height="260" HorizontalContentAlignment="Stretch" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate>
                <DataTemplate>
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="80"/><ColumnDefinition Width="170"/></Grid.ColumnDefinitions>
                    <StackPanel>
                      <TextBlock Text="{Binding Name}" Foreground="{Binding Color}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                      <TextBlock Text="{Binding Process}" Foreground="#8B93A1" FontSize="11" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                    <TextBlock Grid.Column="1" Text="{Binding MemText}" Foreground="{Binding Color}" TextAlignment="Right" VerticalAlignment="Center"/>
                    <TextBlock Grid.Column="2" Text="{Binding State}" Foreground="{Binding Color}" Margin="16,0,0,0" VerticalAlignment="Center"/>
                  </Grid>
                </DataTemplate>
              </ListBox.ItemTemplate>
            </ListBox>
            <TextBlock Style="{StaticResource Hint}" Text="Grey rows are part of the TV's system and can't be closed. Closing an app stops it until you open it again; background services may restart themselves."/>

            <TextBlock Style="{StaticResource H}" Text="Refresh"/>
            <WrapPanel>
              <Button Tag="a:refresh-app" Content="Restart the app on screen" ToolTip="Force-stops the app you're watching and opens it again"/>
              <Button Tag="a:refresh-home" Content="Refresh home screen" ToolTip="Restarts the home screen app"/>
              <Button Tag="a:reboot" Style="{StaticResource Danger}" Content="Restart TV"/>
            </WrapPanel>
            <TextBlock Style="{StaticResource Hint}" Text="Use these when an app freezes or the home screen gets slow. A full restart also frees memory held by apps that won't close."/>

            <TextBlock Style="{StaticResource H}" Text="Menu animations"/>
            <TextBlock Style="{StaticResource Hint}" Text="Fast halves every menu and app transition, so the TV feels quicker. Off can make some apps look abrupt."/>
            <WrapPanel>
              <Button Tag="a:anim:normal" Content="Normal"/><Button Tag="a:anim:fast" Style="{StaticResource Accent}" Content="Fast (0.5x)"/><Button Tag="a:anim:off" Content="Off"/>
            </WrapPanel>

            <TextBlock Style="{StaticResource H}" Text="Faster control"/>
            <TextBlock Style="{StaticResource Hint}" Text="Quick launch: the app buttons under the remote open your favourite apps in one click, or press Ctrl+1 to Ctrl+4. Pin any app from the Apps tab. Hold rewind, fast-forward, arrows or volume to keep them going."/>
          </StackPanel>
          </ScrollViewer>
        </TabItem>

        <TabItem Header="Keys">
          <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="Numbers"/>
            <UniformGrid Columns="10">
              <Button Tag="k:1" Content="1"/><Button Tag="k:2" Content="2"/><Button Tag="k:3" Content="3"/><Button Tag="k:4" Content="4"/><Button Tag="k:5" Content="5"/>
              <Button Tag="k:6" Content="6"/><Button Tag="k:7" Content="7"/><Button Tag="k:8" Content="8"/><Button Tag="k:9" Content="9"/><Button Tag="k:0" Content="0"/>
            </UniformGrid>
            <TextBlock Style="{StaticResource H}" Text="Inputs"/>
            <WrapPanel>
              <Button Tag="k:tv" Content="Live TV"/><Button Tag="k:hdmi1" Content="HDMI 1"/><Button Tag="k:hdmi2" Content="HDMI 2"/>
              <Button Tag="k:hdmi3" Content="HDMI 3"/><Button Tag="k:hdmi4" Content="HDMI 4"/><Button Tag="k:input" Content="Input list"/>
            </WrapPanel>
            <TextBlock Style="{StaticResource H}" Text="TCL remote extras"/>
            <WrapPanel>
              <Button Tag="k:quickmenu" Content="Quick menu"/><Button Tag="k:info" Content="Info"/><Button Tag="k:guide" Content="Guide"/>
              <Button Tag="k:epg" Content="EPG"/><Button Tag="k:list" Content="Channel list"/><Button Tag="k:lastchannel" Content="Last channel"/>
              <Button Tag="k:captions" Content="Subtitles"/><Button Tag="k:lang" Content="Audio language"/><Button Tag="k:zoom" Content="Picture zoom"/>
              <Button Tag="k:eco" Content="Eco"/><Button Tag="k:usb" Content="USB media"/><Button Tag="k:youtubekey" Content="YouTube button"/>
            </WrapPanel>
            <TextBlock Style="{StaticResource H}" Text="Media"/>
            <WrapPanel>
              <Button Tag="k:stop" Content="Stop"/><Button Tag="k:record" Content="Record (tuner)"/><Button Tag="k:playpause" Content="Play/Pause toggle"/>
            </WrapPanel>
            <TextBlock Style="{StaticResource H}" Text="Android keys"/>
            <TextBlock Style="{StaticResource Hint}" Text="These aren't on the remote, so they take about a second to arrive."/>
            <WrapPanel>
              <Button Tag="k:search" Content="Search"/><Button Tag="k:settings" Content="Android settings"/><Button Tag="k:sleep" Content="Sleep"/>
              <Button Tag="k:wake" Content="Wake"/><Button Tag="k:pageup" Content="Page up"/><Button Tag="k:pagedown" Content="Page down"/>
              <Button Tag="k:delete" Content="Delete (backspace)"/>
            </WrapPanel>
          </StackPanel>
          </ScrollViewer>
        </TabItem>

        <TabItem Header="Restore points">
          <DockPanel>
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Style="{StaticResource Hint}" Margin="3,8,3,6" Text="Take a restore point before trying something new. Check shows what changed since a restore point without changing anything; Restore reverts packages, settings, permissions and launcher."/>
              <DockPanel>
                <Button DockPanel.Dock="Right" Tag="a:rp-new" Style="{StaticResource Accent}" Content="Take restore point"/>
                <CheckBox DockPanel.Dock="Right" x:Name="RpApks" Content="Include app copies" IsChecked="True"/>
                <TextBlock DockPanel.Dock="Left" Text="Name (optional)" VerticalAlignment="Center" Margin="3,0,6,0" Foreground="#AEB6C2"/>
                <TextBox x:Name="RpName" ToolTip="e.g. before-launcher"/>
              </DockPanel>
            </StackPanel>
            <WrapPanel DockPanel.Dock="Bottom" Margin="0,6,0,0">
              <Button Tag="a:rp-check" Style="{StaticResource Accent}" Content="Check differences"/>
              <Button Tag="a:rp-apply" Style="{StaticResource Danger}" Content="Restore selected"/>
              <Button Tag="a:rp-full" Style="{StaticResource Danger}" Content="Full rollback"/>
              <Button Tag="a:rp-list" Content="Refresh list"/>
              <Button Tag="a:rp-folder" Content="Open folder"/>
              <Button Tag="a:guide-restore" Content="Restore guide"/>
            </WrapPanel>
            <ListBox x:Name="PointList" Margin="0,8,0,0"/>
          </DockPanel>
        </TabItem>

        <TabItem Header="Device">
          <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel>
            <DockPanel Margin="0,8,0,0">
              <Button DockPanel.Dock="Right" Tag="a:info" VerticalAlignment="Top" Content="Refresh"/>
              <TextBlock x:Name="InfoText" FontFamily="Consolas" FontSize="12" Foreground="#C9D1DB" TextWrapping="Wrap" Margin="3" Text="Loading TV details..."/>
            </DockPanel>

            <TextBlock Style="{StaticResource H}" Text="Power"/>
            <TextBlock x:Name="PowerHint" Style="{StaticResource Hint}" Text="Turn on uses Wake-on-LAN. The TV only wakes when you press it; nothing in this app turns it on automatically."/>
            <WrapPanel>
              <Button Tag="a:wake" Style="{StaticResource Accent}" Content="Turn on"/>
              <Button Tag="a:standby" Content="Standby"/>
            </WrapPanel>

            <TextBlock Style="{StaticResource H}" Text="Volume"/>
            <DockPanel>
              <TextBlock x:Name="VolText" DockPanel.Dock="Right" Width="60" VerticalAlignment="Center" TextAlignment="Right" Text="-"/>
              <Slider x:Name="VolSlider" Minimum="0" Maximum="100" IsSnapToTickEnabled="True" TickFrequency="1" VerticalAlignment="Center" Margin="3,0"/>
            </DockPanel>

            <TextBlock Style="{StaticResource H}" Text="Open a TV settings page"/>
            <WrapPanel>
              <Button Tag="s:main" Content="Settings"/><Button Tag="s:wifi" Content="Network"/><Button Tag="s:display" Content="Display"/>
              <Button Tag="s:sound" Content="Sound"/><Button Tag="s:apps" Content="Apps"/><Button Tag="s:bluetooth" Content="Bluetooth"/>
              <Button Tag="s:date" Content="Date &amp; time"/><Button Tag="s:accessibility" Content="Accessibility"/>
              <Button Tag="s:developer" Content="Developer options"/><Button Tag="s:about" Content="About"/>
            </WrapPanel>

            <TextBlock Style="{StaticResource H}" Text="Tools"/>
            <WrapPanel>
              <Button Tag="a:cli" Content="Command line (tv ...)"/>
              <Button Tag="a:shell" Content="adb shell on the TV"/>
              <Button Tag="a:folder" Content="Open TV folder"/>
              <Button Tag="a:reboot" Style="{StaticResource Danger}" Content="Restart TV"/>
            </WrapPanel>
          </StackPanel>
          </ScrollViewer>
        </TabItem>
      </TabControl>
    </Grid>

    <!-- Activity log -->
    <Border Grid.Row="2" Margin="0,14,0,0" Style="{StaticResource Panel}" Padding="4">
      <TextBox x:Name="Log" IsReadOnly="True" FontFamily="Consolas" FontSize="12" Background="Transparent" BorderThickness="0"
               Foreground="#AEB6C2" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" VerticalContentAlignment="Top"/>
    </Border>
  </Grid>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($node in $xaml.SelectNodes('//*')) {
  $n = ($node.Attributes | Where-Object { $_.LocalName -eq 'Name' } | Select-Object -First 1).Value
  if ($n) { $ui[$n] = $win.FindName($n) }
}

# --- Helpers ---------------------------------------------------------------
function Write-Log([string]$Message) {
  if (-not $Message.Trim()) { return }
  $ui.Log.AppendText(("[{0}] {1}`r`n" -f (Get-Date -Format 'HH:mm:ss'), $Message.TrimEnd()))
  $ui.Log.ScrollToEnd()
}

function Confirm-Ui([string]$Text) {
  [Windows.MessageBox]::Show($win, $Text, 'TCL TV Remote', 'YesNo', 'Warning') -eq 'Yes'
}

# Background work: runs TvRemoteLib functions off the UI thread; results come back via $OnDone.
$pool = [runspacefactory]::CreateRunspacePool(1, 4); $pool.Open()
$script:Jobs = New-Object System.Collections.ArrayList
function Start-TvTask([string]$Label, [scriptblock]$Work, [object[]]$ArgList = @(), [scriptblock]$OnDone) {
  $code = "param(`$__lib, `$__dev, `$a) . `$__lib; Set-TvDevice `$__dev -NoSave
           try { & { $Work } *>&1 | ForEach-Object { `"`$_`" } } catch { 'Error: ' + `$_.Exception.Message }"
  $ps = [powershell]::Create(); $ps.RunspacePool = $pool
  [void]$ps.AddScript($code).AddArgument($LibPath).AddArgument($script:TvDevice).AddArgument($ArgList)
  [void]$script:Jobs.Add([pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke(); OnDone = $OnDone })
  if ($Label) { Write-Log "$Label..." }
}

$jobTimer = New-Object Windows.Threading.DispatcherTimer
$jobTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$jobTimer.Add_Tick({
  foreach ($j in @($script:Jobs)) {
    if (-not $j.Handle.IsCompleted) { continue }
    $script:Jobs.Remove($j)
    $lines = @()
    try { $lines = @($j.PS.EndInvoke($j.Handle) | ForEach-Object { "$_" }) } catch { $lines = @("Error: $($_.Exception.Message)") }
    $j.PS.Dispose()
    try { if ($j.OnDone) { & $j.OnDone $lines } else { $lines | ForEach-Object { Write-Log $_ } } } catch { Write-Log "Error: $($_.Exception.Message)" }
  }
})

function Send-Key([string]$Name) {
  try {
    $n = Resolve-TvKeyName $Name
    # Android-only keys are slow on Android 8 (input keyevent starts a VM); with keyMode 'keyevent'
    # (Android 11+) every key is fast and goes through the open shell.
    if ($script:TvKeyMode -ne 'keyevent' -and $script:TvAndroidKeys.Contains($n)) { Start-TvTask '' { Send-TvKey $a[0] } @($n) }
    else {
      if (-not $script:TvShell) { Open-TvShell }
      Send-TvKey $n
    }
  } catch { Write-Log "Error: $($_.Exception.Message)" }
}

function Set-Status([bool]$Online) {
  $ui.StatusDot.Fill = (New-Object Windows.Media.BrushConverter).ConvertFromString($(if ($Online) { '#22C55E' } else { '#EF4444' }))
  $ui.StatusText.Text = if ($Online) { 'Connected' } else { 'Not reachable' }
}

$script:Checking = $false; $script:WasOnline = $false
function Update-Status {
  if ($script:Checking) { return }
  $script:Checking = $true
  Start-TvTask '' { if (Test-TvConnection) { 'ONLINE' } else { 'OFFLINE' } } -OnDone {
    param($l)
    $script:Checking = $false
    $on = $l -contains 'ONLINE'
    Set-Status $on
    if ($on -and -not $script:WasOnline) {
      Write-Log "Connected to $($script:TvDevice)."
      Open-TvShell
      if ($script:TvHoldMode -eq 'hid') { Open-TvHid }   # virtual remote for press-and-hold; ready ~2 s later
      Invoke-Action 'apps'; Invoke-Action 'vol-get'; Invoke-Action 'info'; Invoke-Action 'health'; Invoke-Action 'mem-refresh'
    } elseif (-not $on -and ($script:WasOnline -or -not $script:OfflineNoted)) {
      if (-not $script:TvDevice) { Write-Log "Enter your TV's IP address at the top right and press Connect (network debugging must be on)." }
      else { Write-Log "The TV is off or not reachable at $($script:TvDevice). Press 'Turn on' to wake it." }
      $script:OfflineNoted = $true
    }
    if ($on) { $script:OfflineNoted = $false }
    $script:WasOnline = $on
  }
}

function Update-PointList { $ui.PointList.ItemsSource = @(Get-TvRestorePoints) }

# Quick-launch buttons under the remote: the first 4 favourites (Ctrl+1..4).
function Update-QuickLaunch {
  $ui.QuickLaunch.Children.Clear()
  $i = 0
  foreach ($pkg in @($script:TvFavorites) | Select-Object -First 4) {
    $name = Get-TvAppName $pkg
    $b = New-Object Windows.Controls.Button
    $b.Content = $name; $b.Tag = "a:fav-open:$i"; $b.Padding = New-Object Windows.Thickness 6, 6, 6, 6
    $b.ToolTip = "Open $name (Ctrl+$($i + 1))"
    $b.Add_Click({ Invoke-Tag $this.Tag })
    [void]$ui.QuickLaunch.Children.Add($b)
    $i++
  }
}

function Open-Guide([string]$Name) {
  $p = Join-Path $script:TvRoot "docs\$Name"
  if (Test-Path $p) { Start-Process notepad.exe -ArgumentList "`"$p`"" } else { Write-Log "Guide not found: $p" }
}

# --- Network monitor (UI side) ---------------------------------------------
$script:NetNames = @{}; $script:NetPrev = $null; $script:NetBusy = $false; $script:NetMode = 'live'
$netTimer = New-Object Windows.Threading.DispatcherTimer
$netTimer.Interval = [TimeSpan]::FromSeconds(3)

function Set-NetHeaders([string[]]$h) { $ui.NetH1.Text = $h[0]; $ui.NetH2.Text = $h[1]; $ui.NetH3.Text = $h[2]; $ui.NetH4.Text = $h[3] }

function Set-NetRows($rows) {
  $selUid = if ($ui.NetList.SelectedItem) { $ui.NetList.SelectedItem.Uid } else { $null }
  $ui.NetList.ItemsSource = @($rows)
  if ($null -ne $selUid) { $ui.NetList.SelectedItem = @($rows) | Where-Object { $_.Uid -eq $selUid } | Select-Object -First 1 }
}

function Get-NetColor([int]$Uid, [double]$Down, [double]$Up, [double]$Threshold) {
  if ($Uid -eq 2000) { '#8B93A1' } elseif ($Up -gt $Down -and $Up -gt $Threshold) { '#F87171' } else { '#E6E8EB' }
}

function Import-NetNames([scriptblock]$Then) {
  $script:NetNamesThen = $Then   # OnDone runs later from the timer, outside this function's scope
  Start-TvTask '' { $m = Get-TvUidMap -Refresh; foreach ($u in $m.Names.Keys) { "U|$u|$($m.Names[$u])" } } -OnDone {
    param($l)
    foreach ($x in $l) { if ($x -like 'U|*') { $p = $x -split '\|', 3; $script:NetNames[[int]$p[1]] = $p[2] } else { Write-Log $x } }
    if ($script:NetNamesThen) { & $script:NetNamesThen }
  }
}

function Get-NetName([int]$Uid) { if ($script:NetNames.ContainsKey($Uid)) { $script:NetNames[$Uid] } else { "uid $Uid" } }

$netTimer.Add_Tick({
  if ($script:NetBusy -or -not $script:WasOnline) { if (-not $script:WasOnline) { $ui.NetStatus.Text = 'Paused: TV not reachable' }; return }
  $script:NetBusy = $true
  Start-TvTask '' { $s = Get-TvTrafficSnapshot; "T|$($s.Time.Ticks)"; foreach ($u in $s.Bytes.Keys) { "B|$u|$($s.Bytes[$u][0])|$($s.Bytes[$u][1])" } } -OnDone {
    param($l)
    $script:NetBusy = $false
    $t = $null; $bytes = @{}
    foreach ($x in $l) {
      if ($x -like 'T|*') { $t = [datetime][long]($x -split '\|')[1] }
      elseif ($x -like 'B|*') { $p = $x -split '\|'; $bytes[[int]$p[1]] = @([long]$p[2], [long]$p[3]) }
      else { Write-Log $x }
    }
    if (-not $t -or $script:NetMode -ne 'live') { return }
    $prev = $script:NetPrev; $script:NetPrev = [pscustomobject]@{ Time = $t; Bytes = $bytes }
    $dt = if ($prev) { ($t - $prev.Time).TotalSeconds } else { 0 }
    $rows = foreach ($u in $bytes.Keys) {
      $pb = if ($prev -and $prev.Bytes.ContainsKey($u)) { $prev.Bytes[$u] } else { $bytes[$u] }
      $dr = if ($dt -gt 0) { ($bytes[$u][0] - $pb[0]) / $dt } else { 0 }
      $ur = if ($dt -gt 0) { ($bytes[$u][1] - $pb[1]) / $dt } else { 0 }
      $heavy = ($ur -gt $dr -and $ur -gt 50KB) -or ($bytes[$u][1] -gt $bytes[$u][0] -and $bytes[$u][1] -gt 100MB)
      [pscustomobject]@{ Uid = $u; App = Get-NetName $u; C1 = Format-TvRate $dr; C2 = Format-TvRate $ur
                         C3 = Format-TvBytes $bytes[$u][0]; C4 = Format-TvBytes $bytes[$u][1]
                         Color = $(if ($u -eq 2000) { '#8B93A1' } elseif ($heavy) { '#F87171' } else { '#E6E8EB' })
                         Rate = $dr + $ur; Total = $bytes[$u][0] + $bytes[$u][1] }
    }
    if (-not $bytes.Count) {   # /proc/net/xt_qtaguid is gone on Android 9+
      Stop-NetMonitor; $ui.NetStatus.Text = "This TV doesn't expose live per-app traffic (Android 9+). Use History instead."
      return
    }
    Set-NetRows (@($rows) | Sort-Object Rate, Total -Descending | Select-Object -First 30)
    $ui.NetStatus.Text = "Live - updated $($t.ToString('HH:mm:ss'))"
  }
})

function Start-NetMonitor {
  $script:NetMode = 'live'; $script:NetPrev = $null
  Set-NetHeaders 'Down now', 'Up now', 'Down since boot', 'Up since boot'
  $ui.NetToggle.Content = 'Stop live monitor'; $ui.NetStatus.Text = 'Starting...'
  Import-NetNames { $netTimer.Start() }
}

function Stop-NetMonitor { $netTimer.Stop(); $ui.NetToggle.Content = 'Start live monitor'; if ($script:NetMode -eq 'live') { $ui.NetStatus.Text = 'Stopped' } }

function Show-NetConnections {
  $sel = $ui.NetList.SelectedItem
  if (-not $sel) { $ui.ConnTitle.Text = 'Connections (select an app above)'; $ui.ConnList.ItemsSource = $null; return }
  $ui.ConnTitle.Text = "Connections of $($sel.App) - loading..."
  Start-TvTask '' {
    $c = @(Get-TvConnections ([int]$a[0]))
    $dns = @{}
    foreach ($ip in $c.Ip | Sort-Object -Unique) { if ($ip -match '^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\.') { $dns[$ip] = 'local network' } else { try { $dns[$ip] = [Net.Dns]::GetHostEntry($ip).HostName } catch { $dns[$ip] = '(no name)' } } }
    foreach ($x in $c) { "C|$($x.Ip):$($x.Port)|$($dns[$x.Ip])" }
  } @($sel.Uid, $sel.App) -OnDone {
    param($l)
    $items = foreach ($x in $l) { if ($x -like 'C|*') { $p = $x -split '\|', 3; [pscustomobject]@{ Remote = $p[1]; Host = $p[2] } } }
    $ui.ConnList.ItemsSource = @($items | Sort-Object Remote -Unique)
    $name = if ($ui.NetList.SelectedItem) { $ui.NetList.SelectedItem.App } else { 'app' }
    $ui.ConnTitle.Text = "Connections of $name ($(@($items).Count) open)"
  }
}

function Show-CaptureResult($lines) {
  $p = $lines | Where-Object { $_ -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $_) } | Select-Object -Last 1
  if ($p) { Write-Log "Saved $p"; Start-Process $p }
  $lines | Where-Object { $_ -ne $p } | ForEach-Object { Write-Log $_ }   # errors, or why a picture is black
}

$script:VolBusy = $false
function Invoke-Action([string]$Action) {
  $name, $param = $Action -split ':', 2
  switch ($name) {
    'connect' {
      Close-TvShell; Close-TvHid; $script:WasOnline = $false
      if (-not $ui.DeviceBox.Text.Trim()) { Write-Log "Type the TV's IP address first (TV Settings > Network shows it)."; return }
      Set-TvDevice $ui.DeviceBox.Text.Trim(); $ui.DeviceBox.Text = $script:TvDevice
      Write-Log "Connecting to $($script:TvDevice)..."; Update-Status
    }
    'mirror'     { [void](Start-TvMirror); Write-Log 'Mirror window starting...' }
    'mirror-off' { [void](Start-TvMirror -ScreenOff); Write-Log 'Mirror starting with the TV panel off (Alt+Shift+O in the mirror turns it back on).' }
    'mirror-rec' { $f = Start-TvMirror -Record; Write-Log "Mirroring and recording to $f. Close the mirror window to finish the file." }
    'apps' {
      Start-TvTask '' { Get-TvApps -Refresh | ForEach-Object { "APP|$($_.Name)|$($_.Package)|$($_.Component)" } } -OnDone {
        param($l)
        $apps = foreach ($x in $l) { if ($x -like 'APP|*') { $p = $x -split '\|'; [pscustomobject]@{ Name = $p[1]; Package = $p[2]; Component = $p[3] } } else { Write-Log $x } }
        $ui.AppList.ItemsSource = @($apps)
        Write-Log "$(@($apps).Count) apps listed."
      }
    }
    'now' {
      Start-TvTask '' { $f = Get-TvForegroundApp; if ($f) { "On screen: $($f.Name) ($($f.Package))" } else { 'On screen: unknown' } } -OnDone {
        param($l) $ui.NowText.Text = ($l -join ' '); $l | ForEach-Object { Write-Log $_ }
      }
    }
    'app-open' {
      $sel = $ui.AppList.SelectedItem
      if (-not $sel) { Write-Log 'Select an app first.'; return }
      Start-TvTask "Opening $($sel.Name)" { Invoke-Tv "am start -n $($a[0])" | Where-Object { $_ -match 'Error' } } @($sel.Component)
    }
    'app-stop' {
      $sel = $ui.AppList.SelectedItem
      if (-not $sel) { Write-Log 'Select an app first.'; return }
      Start-TvTask "Force-stopping $($sel.Name)" { "Stopped $(Stop-TvApp $a[0])" } @($sel.Package)
    }
    'type' {
      $t = $ui.TypeBox.Text
      Start-TvTask 'Typing on the TV' { Send-TvText $a[0] -Enter:$a[1]; 'Text sent.' } @($t, [bool]$ui.EnterAfter.IsChecked)
    }
    'url' {
      $u = $ui.UrlBox.Text.Trim()
      if (-not $u) { Write-Log 'Enter a link first.'; return }
      Start-TvTask "Opening $u on the TV" { Open-TvUrl $a[0] | Where-Object { $_ -match 'Error|Warning' } } @($u)
    }
    'browse' {
      $dlg = New-Object Microsoft.Win32.OpenFileDialog
      $dlg.Filter = 'Media files|*.mp4;*.mkv;*.avi;*.mov;*.webm;*.m4v;*.ts;*.mp3;*.flac;*.wav;*.m4a;*.aac;*.ogg;*.jpg;*.jpeg;*.png;*.gif;*.webp|All files|*.*'
      if ($dlg.ShowDialog($win)) { $ui.FileBox.Text = $dlg.FileName }
    }
    'play' {
      $f = $ui.FileBox.Text.Trim('" ')
      if (-not $f) { Write-Log 'Choose a file first.'; return }
      Start-TvTask "Copying $(Split-Path $f -Leaf) to the TV" { "Copied to $(Send-TvFile $a[0] -Open) and opened it." } @($f)
    }
    'push' {
      $f = $ui.FileBox.Text.Trim('" ')
      if (-not $f) { Write-Log 'Choose a file first.'; return }
      Start-TvTask "Copying $(Split-Path $f -Leaf) to the TV" { "Copied to $(Send-TvFile $a[0])" } @($f)
    }
    'screenshot' { Start-TvTask 'Taking a screenshot' { Save-TvScreenshot } -OnDone { param($l) Show-CaptureResult $l } }
    'record'     { Start-TvTask "Recording the TV screen for $param s" { Save-TvRecording ([int]$a[0]) } @($param) -OnDone { param($l) Show-CaptureResult $l } }
    'captures'   { New-Item -ItemType Directory -Force $script:TvCaptures | Out-Null; Start-Process explorer.exe $script:TvCaptures }
    'rp-list'    { Update-PointList }
    'rp-folder'  { Start-Process explorer.exe (Join-Path $script:TvRoot 'restore-points') }
    'rp-new' {
      Start-TvTask 'Taking a restore point (with app copies this takes about a minute)' { New-TvRestorePointHere $a[0] -SkipApks:(-not $a[1]) } @($ui.RpName.Text.Trim(), [bool]$ui.RpApks.IsChecked) -OnDone {
        param($l) $l | ForEach-Object { Write-Log $_ }; Update-PointList; $ui.RpName.Text = ''
      }
    }
    'rp-check' {
      $p = $ui.PointList.SelectedItem
      Start-TvTask "Comparing the TV with $(if ($p) { $p } else { 'the newest restore point' })" { Invoke-TvRestore $a[0] } @($p)
    }
    'rp-apply' {
      $p = $ui.PointList.SelectedItem
      if (-not $p) { Write-Log 'Select a restore point first.'; return }
      if (-not (Confirm-Ui "Revert the TV to restore point`n`n$p`n`nApps and settings changed since then will be put back. Continue?")) { return }
      Start-TvTask "Restoring $p" { Invoke-TvRestore $a[0] -Apply } @($p)
    }
    'rp-full' {
      $p = $ui.PointList.SelectedItem
      if (-not $p) { Write-Log 'Select a restore point first.'; return }
      if (-not (Confirm-Ui "FULL rollback to`n`n$p`n`nThis also UNINSTALLS apps installed since then (their data is lost) and deletes settings created since then. Continue?")) { return }
      Start-TvTask "Full rollback to $p" { Invoke-TvRestore $a[0] -Apply -Full } @($p)
    }
    'guide-restore' { Open-Guide 'restore-points.md' }
    'guide-scrcpy'  { Open-Guide 'mirroring.md' }
    'info' {
      Start-TvTask '' { $i = Get-TvInfo; foreach ($k in $i.Keys) { '{0,-11} {1}' -f $k, $i[$k] } } -OnDone {
        param($l) $ui.InfoText.Text = ($l -join "`n")
        $model = ($l | Where-Object { $_ -like 'Model *' }) -replace '^Model\s+', ''
        $android = ($l | Where-Object { $_ -like 'Android *' }) -replace '^Android\s+', ''
        if ($model) { $ui.SubTitle.Text = "$model - Android TV $android" }
      }
    }
    'vol-get' {
      Start-TvTask '' { $v = Get-TvVolume; if ($v) { "VOL|$($v.Volume)|$($v.Max)" } } -OnDone {
        param($l)
        $v = $l | Where-Object { $_ -like 'VOL|*' } | Select-Object -First 1
        if ($v) { $p = $v -split '\|'; $script:VolBusy = $true; $ui.VolSlider.Maximum = [int]$p[2]; $ui.VolSlider.Value = [int]$p[1]; $ui.VolText.Text = $p[1]; $script:VolBusy = $false }
      }
    }
    'vol-set' {
      $lvl = [int]$ui.VolSlider.Value
      Start-TvTask '' { $v = Set-TvVolume $a[0]; if ($v) { "Volume set to $($v.Volume)." } } @($lvl)
    }
    'wake' {
      Start-TvTask 'Turning the TV on (Wake-on-LAN), about 5-10 s' { Start-TvWake } -OnDone {
        param($l) $l | ForEach-Object { Write-Log $_ }; $script:WasOnline = $false; Close-TvShell; Update-Status
      }
    }
    'standby' {
      Start-TvTask 'Putting the TV in standby' { Stop-TvPower } -OnDone {
        param($l) $l | ForEach-Object { Write-Log $_ }; Close-TvShell
      }
    }
    'net-toggle' { if ($netTimer.IsEnabled) { Stop-NetMonitor } else { Start-NetMonitor } }
    'net-history' {
      Stop-NetMonitor; $script:NetMode = 'history'
      Set-NetHeaders 'Download', 'Upload', 'Down on screen', 'Up on screen'
      $ui.NetStatus.Text = 'Loading history (a few seconds)...'
      Import-NetNames {
        Start-TvTask '' { foreach ($h in Get-TvNetHistory) { "H|$($h.Uid)|$($h.Down)|$($h.Up)|$($h.DownOnScreen)|$($h.UpOnScreen)|$(if ($h.Since) { $h.Since.ToString('yyyy-MM-dd') })" } } -OnDone {
          param($l)
          $since = ''
          $rows = foreach ($x in $l) {
            if ($x -notlike 'H|*') { Write-Log $x; continue }
            $p = $x -split '\|'; $u = [int]$p[1]; $d = [long]$p[2]; $up = [long]$p[3]; $since = $p[6]
            if ($d + $up -lt 1MB) { continue }
            [pscustomobject]@{ Uid = $u; App = Get-NetName $u; C1 = Format-TvBytes $d; C2 = Format-TvBytes $up; C3 = Format-TvBytes ([long]$p[4]); C4 = Format-TvBytes ([long]$p[5])
                               Color = Get-NetColor $u $d $up 100MB; Total = $d }
          }
          Set-NetRows (@($rows) | Sort-Object Total -Descending)
          $ui.NetStatus.Text = if (@($rows).Count) { "History since $since (Android's records)" } else { "No per-app history available from this TV yet (newer Android keeps it elsewhere)." }
        }
      }
    }
    'net-conns' { Show-NetConnections }
    'health' {
      Start-TvTask '' { $h = Get-TvHealth; foreach ($k in $h.Keys) { '{0,-14} {1}' -f $k, $h[$k] } } -OnDone {
        param($l)
        $ui.HealthText.Text = ($l -join "`n")
        $n = ($l | Where-Object { $_ -like 'Not optimized *' }) -replace '^Not optimized\s+', ''
        if ($n -and $n -ne 'none' -and -not $script:OptimizeHinted) { Write-Log "$(($n -split ':')[0]) app(s) aren't optimized since their last update: Speed tab > Optimize apps makes them faster."; $script:OptimizeHinted = $true }
      }
    }
    'boost'    { Start-TvTask 'Freeing memory' { Invoke-TvBoost } -OnDone { param($l) $l | ForEach-Object { Write-Log $_ }; Invoke-Action 'health'; Invoke-Action 'mem-refresh' } }
    'optimize' { Start-TvTask 'Optimizing apps (about a minute per app; the TV stays usable)' { Optimize-TvApps } -OnDone { param($l) $l | ForEach-Object { Write-Log $_ }; Invoke-Action 'health' } }
    'optimize-all' {
      Start-TvTask 'Optimizing everything (apps take about a minute each; the TV stays usable)' { Invoke-TvOptimizeAll } -OnDone {
        param($l) $l | ForEach-Object { Write-Log $_ }; Invoke-Action 'health'; Invoke-Action 'mem-refresh'
      }
    }
    'clean'    { Start-TvTask 'Clearing app caches' { Invoke-TvCacheClean } -OnDone { param($l) $l | ForEach-Object { Write-Log $_ }; Invoke-Action 'health' } }
    'mem-refresh' {
      $ui.MemTitle.Text = 'Apps using memory (loading...)'
      Start-TvTask '' { $free = Get-TvFreeRam; "FREE|$free"; foreach ($r in Get-TvMemoryUsage) { "M|$($r.Name)|$($r.Process)|$($r.MB)|$($r.State)|$($r.Closable)" } } -OnDone {
        param($l)
        $free = ''; $rows = foreach ($x in $l) {
          if ($x -like 'FREE|*') { $free = ($x -split '\|')[1]; continue }
          if ($x -notlike 'M|*') { Write-Log $x; continue }
          $p = $x -split '\|'; $closable = $p[5] -eq 'True'
          [pscustomobject]@{ Name = $p[1]; Process = $p[2]; MB = [double]$p[3]; MemText = ('{0:N1} MB' -f [double]$p[3]); State = $p[4]; Closable = $closable
                             Color = $(if (-not $closable) { '#8B93A1' } elseif ($p[4] -eq 'On screen') { '#93C5FD' } else { '#E6E8EB' }) }
        }
        $sel = if ($ui.MemList.SelectedItem) { $ui.MemList.SelectedItem.Process } else { $null }
        $ui.MemList.ItemsSource = @($rows)
        if ($sel) { $ui.MemList.SelectedItem = @($rows) | Where-Object { $_.Process -eq $sel } | Select-Object -First 1 }
        $ui.MemTitle.Text = "Apps using memory ({0:N0} MB in {1} processes, {2} MB free)" -f (@($rows) | Measure-Object MB -Sum).Sum, @($rows).Count, $free
      }
    }
    'mem-close' {
      $sel = $ui.MemList.SelectedItem
      if (-not $sel) { Write-Log 'Select an app in the memory list first.'; return }
      if (-not $sel.Closable) { Write-Log "$($sel.Name) is part of the TV's system and can't be closed."; return }
      if ($sel.State -eq 'On screen' -and -not (Confirm-Ui "$($sel.Name) is on screen right now. Close it?")) { return }
      Start-TvTask "Closing $($sel.Name)" { Stop-TvProcessApp $a[0] } @($sel.Process) -OnDone { param($l) $l | ForEach-Object { Write-Log $_ }; Invoke-Action 'mem-refresh' }
    }
    'refresh-app'  { Start-TvTask 'Restarting the app on screen' { Restart-TvForegroundApp } }
    'refresh-home' { Start-TvTask 'Refreshing the home screen' { Restart-TvHome } }
    'fav-pin' {
      $sel = $ui.AppList.SelectedItem
      if (-not $sel) { Write-Log 'Select an app first.'; return }
      [void](Add-TvFavorite $sel.Package); Update-QuickLaunch
      Write-Log "$($sel.Name) pinned to quick launch (Ctrl+1)."
    }
    'fav-open' {
      $pkg = @($script:TvFavorites)[[int]$param]
      if (-not $pkg) { return }
      Start-TvTask "Opening $(Get-TvAppName $pkg)" { $app = Start-TvApp $a[0]; if (-not $app) { "Couldn't open $($a[0])." } } @($pkg)
    }
    'anim' {
      Start-TvTask "Setting menu animations to $param" { "Animations: $(Set-TvAnimationSpeed $a[0])" } @($param) -OnDone {
        param($l) $l | ForEach-Object { Write-Log $_ }; Invoke-Action 'info'
      }
    }
    'cli' {
      Start-Process powershell.exe -ArgumentList "-NoExit -NoProfile -Command `"Set-Location -LiteralPath '$($script:TvRoot)'; .\tv.ps1 help`""
    }
    'shell'  { Start-Process cmd.exe -ArgumentList "/k title TV shell & `"$(Get-AdbPath)`" -s $($script:TvDevice) shell" }
    'folder' { Start-Process explorer.exe $script:TvRoot }
    'reboot' {
      if (-not (Confirm-Ui 'Restart the TV now? It takes about a minute to come back.')) { return }
      Start-TvTask 'Restarting the TV' {
        if (-not (Test-TvConnection)) { "The TV is off or not reachable, so it can't be restarted. Press 'Turn on' first." }
        else { Restart-Tv; 'The TV is restarting (about a minute). The remote reconnects automatically when it is back.' }
      } -OnDone { param($l) $l | ForEach-Object { Write-Log $_ }; if ($l -match 'is restarting') { Close-TvShell; $script:WasOnline = $false } }
    }
    default { Write-Log "Unknown action '$Action'." }
  }
}

function Invoke-Tag([string]$Tag) {
  try {
    $kind, $value = $Tag -split ':', 2
    switch ($kind) {
      'k' { Send-Key $value }
      'a' { Invoke-Action $value }
      's' { Start-TvTask "Opening $value settings on the TV" { Open-TvSettings $a[0] | Where-Object { $_ -match 'Error' } } @($value) }
    }
  } catch { Write-Log "Error: $($_.Exception.Message)" }
}

# --- Wire up ---------------------------------------------------------------
function Get-Descendants($Node) {
  foreach ($c in [Windows.LogicalTreeHelper]::GetChildren($Node)) {
    if ($c -is [Windows.DependencyObject]) { $c; Get-Descendants $c }
  }
}
# Press-and-hold keys (Tag "h:<key>"): key-down on press, key-up on release, so the TV keeps
# repeating (seeking, scrolling, volume) for as long as the button or PC key is held.
$script:HeldKey = $null
$holdWatchdog = New-Object Windows.Threading.DispatcherTimer
$holdWatchdog.Interval = [TimeSpan]::FromSeconds(120)   # safety: never leave a key down longer than this
$holdWatchdog.Add_Tick({ Stop-HeldKey; Write-Log 'Released a key held for 2 minutes (safety limit).' })

function Start-HeldKey([string]$Name) {
  if ($script:HeldKey) { Stop-HeldKey }
  try { Send-TvKeyDown $Name; $script:HeldKey = $Name; $holdWatchdog.Stop(); $holdWatchdog.Start() } catch { Write-Log "Error: $($_.Exception.Message)" }
}

function Stop-HeldKey {
  $holdWatchdog.Stop()
  if (-not $script:HeldKey) { return }
  $k = $script:HeldKey; $script:HeldKey = $null
  try { Send-TvKeyUp $k } catch { Write-Log "Error: $($_.Exception.Message)" }
}

foreach ($b in Get-Descendants $win | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Tag }) {
  if ("$($b.Tag)" -like 'h:*') {
    $b.Add_PreviewMouseLeftButtonDown({ Start-HeldKey ("$($this.Tag)" -replace '^h:', '') })
    $b.Add_PreviewMouseLeftButtonUp({ Stop-HeldKey })
    $b.Add_LostMouseCapture({ Stop-HeldKey })
  } else {
    $b.Add_Click({ Invoke-Tag $this.Tag })
  }
}

$ui.AppList.Add_MouseDoubleClick({ Invoke-Action 'app-open' })
# Opening the Speed tab refreshes its health report and memory list (SelectionChanged also
# bubbles up from the lists inside the tabs, so only react to the tab control itself).
$ui.Tabs.Add_SelectionChanged({
  param($s, $e)
  if ($e.OriginalSource -eq $ui.Tabs -and $ui.Tabs.SelectedItem.Header -eq 'Speed' -and $script:WasOnline) { Invoke-Action 'health'; Invoke-Action 'mem-refresh' }
})
$ui.NetList.Add_MouseDoubleClick({ Show-NetConnections })
$ui.TypeBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Invoke-Action 'type'; $e.Handled = $true } })
$ui.UrlBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Invoke-Action 'url'; $e.Handled = $true } })
$ui.DeviceBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Invoke-Action 'connect'; $e.Handled = $true } })
$ui.VolSlider.Add_ValueChanged({ $ui.VolText.Text = [int]$ui.VolSlider.Value })
$ui.VolSlider.Add_PreviewMouseUp({ if (-not $script:VolBusy) { Invoke-Action 'vol-set' } })
$ui.VolSlider.Add_KeyUp({ if (-not $script:VolBusy) { Invoke-Action 'vol-set' } })

$keyMap = @{
  Up = 'up'; Down = 'down'; Left = 'left'; Right = 'right'; Return = 'ok'; Back = 'back'; Escape = 'back'
  H = 'home'; M = 'menu'; OemPlus = 'volup'; Add = 'volup'; OemMinus = 'voldown'; Subtract = 'voldown'
  PageUp = 'chup'; PageDown = 'chdown'; Space = 'playpause'
  D0 = '0'; D1 = '1'; D2 = '2'; D3 = '3'; D4 = '4'; D5 = '5'; D6 = '6'; D7 = '7'; D8 = '8'; D9 = '9'
  NumPad0 = '0'; NumPad1 = '1'; NumPad2 = '2'; NumPad3 = '3'; NumPad4 = '4'; NumPad5 = '5'; NumPad6 = '6'; NumPad7 = '7'; NumPad8 = '8'; NumPad9 = '9'
}
$win.Add_PreviewKeyDown({
  param($s, $e)
  # Ctrl+1..4: quick launch, from anywhere in the window.
  if ([Windows.Input.Keyboard]::Modifiers -eq 'Control' -and "$($e.Key)" -match '^(D|NumPad)([1-4])$') {
    Invoke-Action "fav-open:$([int]$Matches[2] - 1)"; $e.Handled = $true; return
  }
  $f = [Windows.Input.Keyboard]::FocusedElement
  if ($f -is [Windows.Controls.TextBox] -or $f -is [Windows.Controls.ListBoxItem] -or $f -is [Windows.Controls.ListBox] -or $f -is [Windows.Controls.Slider]) { return }
  if ([Windows.Input.Keyboard]::Modifiers -ne 'None') { return }
  $k = "$($e.Key)"
  if (-not $keyMap.ContainsKey($k)) { return }
  $e.Handled = $true
  $tvKey = $keyMap[$k]
  if ($holdKeys -contains $tvKey) {
    if (-not $e.IsRepeat -and $script:HeldKey -ne $tvKey) { Start-HeldKey $tvKey }   # Windows auto-repeat is ignored; the TV repeats itself
  } else { Send-Key $tvKey }
})
$holdKeys = 'up', 'down', 'left', 'right', 'volup', 'voldown', 'chup', 'chdown'
$win.Add_PreviewKeyUp({
  param($s, $e)
  $k = "$($e.Key)"
  if ($keyMap.ContainsKey($k) -and $script:HeldKey -eq $keyMap[$k]) { Stop-HeldKey; $e.Handled = $true }
})
$win.Add_Deactivated({ Stop-HeldKey })   # switching windows mid-hold releases the key

$statusTimer = New-Object Windows.Threading.DispatcherTimer
$statusTimer.Interval = [TimeSpan]::FromSeconds(15)
$statusTimer.Add_Tick({ Update-Status })

$win.Add_Closed({
  Stop-HeldKey; $jobTimer.Stop(); $statusTimer.Stop(); $netTimer.Stop(); Close-TvShell; Close-TvHid
  try { $pool.Close(); $pool.Dispose() } catch { }
})

$iconPath = Join-Path $PSScriptRoot 'assets\tcl-remote.png'
if (Test-Path $iconPath) {
  $img = New-Object Windows.Media.Imaging.BitmapImage
  $img.BeginInit(); $img.UriSource = New-Object Uri $iconPath; $img.CacheOption = 'OnLoad'; $img.EndInit()
  $win.Icon = $img; $ui.Logo.Source = $img
}

# --- Window placement ---------------------------------------------------------
# The window is always sized to fit the screen it opens on, with its title bar on-screen, so the
# minimize/maximize/close buttons are reachable even on small laptop screens. Position and
# size are remembered between runs; a remembered spot on a screen that is no longer there is ignored.
Add-Type -AssemblyName System.Windows.Forms
$WindowStatePath = if ($WindowStateFile) { $WindowStateFile } else { Join-Path $PSScriptRoot 'tv-window.json' }
$script:DipScale = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Height / [Windows.SystemParameters]::PrimaryScreenHeight
$DesignWidth = 1080; $DesignHeight = 880; $DesignMinWidth = 900; $DesignMinHeight = 560

function Get-WorkAreaDip($Screen) {
  $r = $Screen.WorkingArea; $s = $script:DipScale
  New-Object Windows.Rect ($r.X / $s), ($r.Y / $s), ($r.Width / $s), ($r.Height / $s)
}

# Screen whose work area contains a point given in WPF units, or $null.
function Get-ScreenAt([double]$X, [double]$Y) {
  $p = New-Object Drawing.Point ([int]($X * $script:DipScale)), ([int]($Y * $script:DipScale))
  [Windows.Forms.Screen]::AllScreens | Where-Object { $_.WorkingArea.Contains($p) } | Select-Object -First 1
}

function Set-WindowOnScreen($Screen, [double]$Width, [double]$Height, $Left = $null, $Top = $null) {
  $wa = Get-WorkAreaDip $Screen
  $win.MinWidth = [Math]::Min($DesignMinWidth, $wa.Width); $win.MinHeight = [Math]::Min($DesignMinHeight, $wa.Height)
  $w = [Math]::Max($win.MinWidth, [Math]::Min($Width, $wa.Width))
  $h = [Math]::Max($win.MinHeight, [Math]::Min($Height, $wa.Height))
  if ($null -eq $Left -or $null -eq $Top) { $Left = $wa.X + ($wa.Width - $w) / 2; $Top = $wa.Y + ($wa.Height - $h) / 2 }
  $win.Width = $w; $win.Height = $h
  $win.Left = [Math]::Max($wa.X, [Math]::Min([double]$Left, $wa.Right - $w))
  $win.Top = [Math]::Max($wa.Y, [Math]::Min([double]$Top, $wa.Bottom - $h))
}

function Initialize-WindowPlacement {
  $saved = $null
  if ((-not $Snapshot -or $WindowStateFile) -and (Test-Path $WindowStatePath)) { try { $saved = [IO.File]::ReadAllText($WindowStatePath) | ConvertFrom-Json } catch { } }
  if ($saved -and $saved.Width -gt 0) {
    $screen = Get-ScreenAt ($saved.Left + 60) ($saved.Top + 15)   # where the title bar was
    if ($screen) {
      Set-WindowOnScreen $screen $saved.Width $saved.Height $saved.Left $saved.Top
      if ($saved.Maximized) { $win.WindowState = 'Maximized' }
      return
    }
  }
  # First run, or the remembered screen is gone: open centred on the screen with the mouse.
  Set-WindowOnScreen ([Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position)) $DesignWidth $DesignHeight
}

# Pulls the window back if its title bar ends up off every screen (screen unplugged, resolution
# or taskbar changed) or it is taller/wider than its screen. Skipped while the mouse is held (dragging).
function Repair-WindowPlacement {
  if ($win.WindowState -ne 'Normal' -or [Windows.Input.Mouse]::LeftButton -eq 'Pressed') { return }
  $titleScreen = Get-ScreenAt ($win.Left + 60) ($win.Top + 15)
  $target = if ($titleScreen) { $titleScreen }
            else { $c = Get-ScreenAt ($win.Left + $win.Width / 2) ($win.Top + $win.Height / 2); if ($c) { $c } else { [Windows.Forms.Screen]::PrimaryScreen } }
  $wa = Get-WorkAreaDip $target
  if (-not $titleScreen -or $win.Top -lt $wa.Y -or $win.ActualHeight -gt $wa.Height + 1 -or $win.ActualWidth -gt $wa.Width + 1) {
    Set-WindowOnScreen $target $win.Width $win.Height $win.Left $win.Top
  }
}

function Save-WindowPlacement {
  if ($Snapshot -or $WindowStateFile) { return }
  $b = if ($win.WindowState -eq 'Normal') { New-Object Windows.Rect $win.Left, $win.Top, $win.ActualWidth, $win.ActualHeight } else { $win.RestoreBounds }
  if ($b.Width -gt 0) { Save-Json ([ordered]@{ Left = $b.Left; Top = $b.Top; Width = $b.Width; Height = $b.Height; Maximized = ($win.WindowState -eq 'Maximized') }) $WindowStatePath }
}

# Smaller windows get a shorter activity log and connection list, so the main area keeps its room.
$win.Add_SizeChanged({
  $extra = [Math]::Max(0, $win.ActualHeight - 760)   # full sizes from ~880 tall; smallest at 760 and below
  $ui.LogRow.Height = New-Object Windows.GridLength ([Math]::Min(120, 74 + $extra / 2))
  $ui.ConnList.Height = [Math]::Min(140, 70 + $extra / 2)
})

$placementTimer = New-Object Windows.Threading.DispatcherTimer
$placementTimer.Interval = [TimeSpan]::FromSeconds(2)
$placementTimer.Add_Tick({ Repair-WindowPlacement })
$win.Add_Closing({ Save-WindowPlacement; $placementTimer.Stop() })
Initialize-WindowPlacement
$win.Add_ContentRendered({ Repair-WindowPlacement; $placementTimer.Start() })

if ($Snapshot) {
  $snapTimer = New-Object Windows.Threading.DispatcherTimer
  $snapTimer.Interval = [TimeSpan]::FromSeconds($SnapshotDelay)
  $snapTimer.Add_Tick({
    $snapTimer.Stop()
    if ($DemoAddress) {   # documentation screenshots: show an example address instead of the real one
      $ui.InfoText.Text = $ui.InfoText.Text -replace [regex]::Escape("$($script:TvDevice)"), $DemoAddress
      $ui.Log.Text = $ui.Log.Text -replace [regex]::Escape("$($script:TvDevice)"), $DemoAddress
      $ui.DeviceBox.Text = $DemoAddress; $win.UpdateLayout()
    }
    $root = $win.Content
    $w = [int]$root.ActualWidth + 32; $h = [int]$root.ActualHeight + 32
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    $dc.DrawRectangle($win.Background, $null, (New-Object Windows.Rect 0, 0, $w, $h))
    $dc.DrawRectangle((New-Object Windows.Media.VisualBrush $root), $null, (New-Object Windows.Rect 16, 16, $root.ActualWidth, $root.ActualHeight))
    $dc.Close()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Snapshot); $enc.Save($fs); $fs.Close()
    $titleScreen = Get-ScreenAt ($win.Left + 60) ($win.Top + 15)
    [IO.File]::WriteAllText("$Snapshot.txt", ("Left={0} Top={1} Width={2} Height={3} State={4} TitleOnScreen={5}" -f $win.Left, $win.Top, $win.ActualWidth, $win.ActualHeight, $win.WindowState, $(if ($titleScreen) { $titleScreen.DeviceName } else { 'NONE' })))
    $win.Close()
  })
  $win.Add_ContentRendered({
    $ui.Tabs.SelectedIndex = $SnapshotTab; $snapTimer.Start()
    if ($SnapshotAction) { $a2 = New-Object Windows.Threading.DispatcherTimer; $a2.Interval = [TimeSpan]::FromSeconds(4); $a2.Add_Tick({ $this.Stop(); Invoke-Action $SnapshotAction }.GetNewClosure()); $a2.Start() }
  })
}

$ui.DeviceBox.Text = $script:TvDevice
Update-PointList
Update-QuickLaunch
Write-Log 'TCL TV Remote started.'
$jobTimer.Start(); $statusTimer.Start()
Update-Status
[void]$win.ShowDialog()

} catch {
  $msg = "$(Get-Date -Format s)  $($_.Exception.Message)`r`n$($_.ScriptStackTrace)`r`n"
  Add-Content -Path $ErrorLogPath -Value $msg -Encoding UTF8
  [Windows.MessageBox]::Show("TCL TV Remote could not start:`n`n$($_.Exception.Message)`n`nDetails were saved to $ErrorLogPath", 'TCL TV Remote', 'OK', 'Error') | Out-Null
}
