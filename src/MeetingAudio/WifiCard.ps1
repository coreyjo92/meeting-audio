function Save-WifiSheet($wifiRows,$pageRows,$link,$destination) {
    $sheet=[Drawing.Bitmap]::new(1800,1200)
    $sheet.SetResolution(300,300)
    $canvas=[Drawing.Graphics]::FromImage($sheet)
    $align=[Drawing.StringFormat]::new()
    $align.Alignment='Center'
    $align.LineAlignment='Center'
    $ink=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(16,64,74))
    function Write-CardLine($line,$center,$top,$width,$pixels,$style) {
        $font=[Drawing.Font]::new('Segoe UI',[single]$pixels,[Drawing.FontStyle]$style,[Drawing.GraphicsUnit]::Pixel)
        try {
            $box=[Drawing.RectangleF]::new(($center-$width/2),$top,$width,100)
            $canvas.DrawString($line,$font,$ink,$box,$align)
        } finally { $font.Dispose() }
    }
    function Draw-CardCode($matrix,$center) {
        $unit=[int][Math]::Floor(690.0/($matrix.Count+8))
        $half=[int][Math]::Floor($matrix.Count*$unit/2)
        for($iy=0;$iy -lt $matrix.Count;$iy++){
            for($ix=0;$ix -lt $matrix.Count;$ix++){
                if($matrix[$iy][$ix] -eq [char]'1'){
                    $canvas.FillRectangle([Drawing.Brushes]::Black,($center-$half+$ix*$unit),(580-$half+$iy*$unit),$unit,$unit)
                }
            }
        }
    }
    try {
        $canvas.Clear([Drawing.Color]::White)
        $canvas.TextRenderingHint='AntiAliasGridFit'
        Write-CardLine 'Meeting Audio' 900 26 1700 68 Bold
        Write-CardLine '1. Join Wi-Fi' 450 135 850 52 Bold
        Write-CardLine '2. Listen live' 1350 135 850 52 Bold
        Draw-CardCode $wifiRows 450
        Draw-CardCode $pageRows 1350
        Write-CardLine 'Scan and confirm to join.' 450 917 850 37 Regular
        Write-CardLine 'Scan and tap Listen live.' 1350 917 850 37 Regular
        Write-CardLine 'Already on the Kingdom Hall Wi-Fi? Start with step 2.' 900 1000 1740 43 Bold
        Write-CardLine $link 900 1088 1740 36 Regular
        $sheet.Save($destination,[Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $ink.Dispose()
        $align.Dispose()
        $canvas.Dispose()
        $sheet.Dispose()
    }
}

function Show-WifiCard($owner,[string]$link) {
    $cardForm=New-Object Windows.Forms.Form
    $cardForm.Icon = $form.Icon
    $cardForm.Text='Meeting Audio | Wi-Fi and listening card'
    $cardForm.Font=$owner.Font
    $cardForm.StartPosition='CenterParent'
    $cardForm.FormBorderStyle='FixedDialog'
    $cardForm.MaximizeBox=$false
    $cardForm.MinimizeBox=$false
    $cardForm.ClientSize=[Drawing.Size]::new(550,446)
    function Add-WifiField($kind,$caption,$x,$y,$w,$h){
        $field=New-Object ('System.Windows.Forms.'+$kind)
        $field.Text=$caption
        $field.SetBounds($x,$y,$w,$h)
        $cardForm.Controls.Add($field)
        return $field
    }
    $null=Add-WifiField Label 'Print two codes together. Scan the first to join Wi-Fi and the second to open the listening page.' 22 16 506 52
    $null=Add-WifiField Label 'Wi-Fi name (SSID)' 22 72 500 24
    $ssidBox=Add-WifiField TextBox '' 22 98 506 30
    $null=Add-WifiField Label 'Wi-Fi password (WPA/WPA2 Personal)' 22 142 505 24
    $passBox=Add-WifiField TextBox '' 22 168 506 30
    $passBox.UseSystemPasswordChar=$true
    $openNet=Add-WifiField CheckBox 'Open network (no password)' 22 207 295 34
    $hiddenNet=Add-WifiField CheckBox 'Hidden network' 324 207 204 34
    $openNet.Add_CheckedChanged({
        $passBox.Enabled= -not $openNet.Checked
        if($openNet.Checked){$passBox.Clear()}
    })
    $null=Add-WifiField Label 'Anyone with this card can read the Wi-Fi password. Use a guest network that allows access to the audio PC. Details are saved only in the exported image.' 22 254 506 80
    $linkLabel=Add-WifiField Label $link 22 340 506 35
    $linkLabel.UseMnemonic=$false
    $saveCard=Add-WifiField Button 'Save card PNG...' 215 386 195 38
    $cancelCard=Add-WifiField Button 'Close' 420 386 108 38
    $cancelCard.DialogResult='Cancel'
    $cardForm.CancelButton=$cancelCard
    $saveCard.Add_Click({
        $picker=$null
        try {
            $nameLength=[Text.Encoding]::UTF8.GetByteCount($ssidBox.Text)
            $keyLength=[Text.Encoding]::UTF8.GetByteCount($passBox.Text)
            if($nameLength -lt 1 -or $nameLength -gt 32){
                [void][Windows.Forms.MessageBox]::Show($cardForm,'Enter a Wi-Fi name of 1 to 32 bytes.')
                return
            }
            if(!$openNet.Checked -and ($keyLength -lt 8 -or $keyLength -gt 63)){
                [void][Windows.Forms.MessageBox]::Show($cardForm,'Enter a personal Wi-Fi password of 8 to 63 bytes.')
                return
            }
            $wifiRows=[MeetingAudio.QrCode]::Wifi($ssidBox.Text,$passBox.Text,$openNet.Checked,$hiddenNet.Checked)
            $pageRows=[MeetingAudio.QrCode]::Encode($link)
            $picker=New-Object Windows.Forms.SaveFileDialog
            $picker.Filter='PNG image (*.png)|*.png'
            $picker.FileName='Kingdom-Hall-WiFi-and-Audio.png'
            $picker.DefaultExt='png'
            $picker.OverwritePrompt=$true
            if($picker.ShowDialog($cardForm) -eq [Windows.Forms.DialogResult]::OK){
                Save-WifiSheet $wifiRows $pageRows $link $picker.FileName
                $cardForm.Close()
            }
        } catch {
            [void][Windows.Forms.MessageBox]::Show($cardForm,'Could not save the card. Check the network details and choose a writable folder.')
        } finally { if($picker){$picker.Dispose()} }
    })
    try { [void]$cardForm.ShowDialog($owner) }
    finally { $passBox.Clear(); $cardForm.Dispose() }
}
