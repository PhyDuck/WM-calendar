#!/usr/bin/perl
# 理财收益日历：Mac 端本地服务。只监听本机，做两件事：读写 data 文件夹里的账本；向招行和中债的公开网页查产品、净值和收益率。
use strict; use warnings;
use IO::Socket::INET; use IO::Select; use File::Basename; use Cwd 'abs_path';

my $CMB = 'https://mobile.cmbchina.com/IEntrustFinance';
my $BOND = 'https://yield.chinabond.com.cn/cbweb-pbc-web/pbc/historyQuery';
my $app = dirname(abs_path($0)); my $dir = dirname($app) . '/data';
mkdir $dir unless -d $dir; -d $dir && -w $dir or die "没有权限在这个文件夹里保存账本：$dir\n";
$SIG{PIPE} = 'IGNORE'; $| = 1;

my ($srv, $port);
for my $p (8377 .. 8396) {
  $srv = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $p, Proto => 'tcp', Listen => 32, ReuseAddr => 1);
  if ($srv) { $port = $p; last }
}
$srv or die "启动失败：8377 到 8396 端口都被占用。\n";
print "\n  理财收益日历已启动：http://127.0.0.1:$port\n  使用时请不要关闭这个窗口，关掉就是退出。\n\n";
system('/usr/bin/open', "http://127.0.0.1:$port/") if -x '/usr/bin/open';

sub slurp { my $f = shift; open(my $h, '<:raw', $f) or return undef; local $/; my $x = <$h>; close $h; return $x }
sub reply {
  my ($c, $code, $type, $body) = @_;
  my %t = (200 => 'OK', 400 => 'Bad Request', 403 => 'Forbidden', 404 => 'Not Found', 500 => 'Error', 502 => 'Bad Gateway');
  my $m = "HTTP/1.1 $code $t{$code}\r\nContent-Type: $type; charset=utf-8\r\nContent-Length: " . length($body)
    . "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n$body";
  my $o = 0; $c->blocking(1);
  while ($o < length $m) { my $n = syswrite($c, $m, length($m) - $o, $o); last unless defined $n; $o += $n }
}
sub fetch { # 不经过 shell，参数都已校验
  my $pid = open(my $p, '-|', '/usr/bin/curl', '-sS', '-f', '-m', '25', '-A', 'Mozilla/5.0', @_) or return undef;
  binmode $p; local $/; my $x = <$p>; return close($p) && defined $x && length $x ? $x : undef;
}
sub handle {
  my ($c, $method, $url, $h, $body) = @_;
  my $host = $h->{host} // '';
  return reply($c, 403, 'text/plain', '拒绝访问') unless $host eq "127.0.0.1:$port" || $host eq "localhost:$port";
  my ($path, $qs) = split /\?/, $url, 2; my %q = map { my ($k, $v) = split /=/, $_, 2; ($k => $v // '') } split /&/, $qs // '';
  return reply($c, 200, 'text/html', slurp("$app/index.html") // '缺少网页文件，请重新解压') if $method eq 'GET' && $path eq '/';
  return reply($c, 404, 'text/plain', '没有这个页面') unless $path =~ m{^/api/};
  return reply($c, 403, 'text/plain', '拒绝访问') unless ($h->{'x-ledger'} // '') eq '1';
  if ($method eq 'GET' && $path eq '/api/all') {
    my @o; opendir(my $d, $dir) or return reply($c, 500, 'text/plain', '读不到账本文件夹');
    for my $f (sort readdir $d) {
      next unless $f =~ /^((?:products|navs|meta|market)__[A-Za-z0-9_.\-]{1,60})\.json$/;
      my $n = $1; my $x = slurp("$dir/$f"); push @o, "\"$n\":$x" if defined $x && $x =~ /^\s*\{.*\}\s*$/s;
    }
    return reply($c, 200, 'application/json', '{' . join(',', @o) . '}');
  }
  if ($path eq '/api/doc') {
    my $n = $q{name} // ''; return reply($c, 400, 'text/plain', '名称不对') unless $n =~ /^(?:products|navs|meta|market)__[A-Za-z0-9_.\-]{1,60}$/;
    my $f = "$dir/$n.json";
    if ($method eq 'DELETE') { unlink $f; return reply($c, 200, 'text/plain', 'ok') }
    if ($method eq 'PUT') {
      return reply($c, 400, 'text/plain', '内容不对') unless $body =~ /^\{.*\}$/s;
      open(my $w, '>:raw', "$f.tmp") or return reply($c, 500, 'text/plain', '账本文件夹不能写入');
      my $ok = print {$w} $body; $ok = close($w) && $ok;
      return reply($c, 500, 'text/plain', '账本没有写进硬盘，请检查剩余空间') unless $ok && rename("$f.tmp", $f);
      return reply($c, 200, 'text/plain', 'ok');
    }
  }
  if ($method eq 'POST' && $path =~ m{^/api/(nav|info)$}) {
    my $k = $1; my ($code, $typ) = ($q{code} // '', $q{typ} // 'Z');
    return reply($c, 400, 'text/plain', '代码格式不对') unless $code =~ /^[A-Z0-9]{4,12}$/ && $typ =~ /^[AZ]$/;
    my $x = fetch('-X', 'POST', '-H', 'Content-Type: application/json; charset=UTF-8', '-H', 'X-Requested-With: XMLHttpRequest', '-H', 'Accept: application/json',
      '--data-binary', $k eq 'nav' ? qq({"prdCode":"$code","saCode":"D07","datTyp":"$typ"}) : qq({"prdCode":"$code","saCode":"D07"}),
      $CMB . ($k eq 'nav' ? '/product-statistics/net-value-chart' : '/sa-finance-detail/prd-info'));
    return defined $x ? reply($c, 200, 'application/json', $x) : reply($c, 502, 'text/plain', '连不上招行，请检查网络');
  }
  if ($method eq 'POST' && $path eq '/api/curves') {
    my ($a, $b) = ($q{a} // '', $q{b} // '');
    return reply($c, 400, 'text/plain', '日期不对') if grep { !/^\d{4}-\d\d-\d\d$/ } $a, $b;
    my $x = fetch("$BOND?startDate=$a&endDate=$b&gjqx=0&qxId=ycqx&locale=cn_ZH");
    return defined $x ? reply($c, 200, 'application/octet-stream', $x) : reply($c, 502, 'text/plain', '连不上中债网站');
  }
  reply($c, 404, 'text/plain', '没有这个接口');
}

my $sel = IO::Select->new($srv); my %buf; my %at;
while (1) {
  for my $s ($sel->can_read(5)) {
    if ($s == $srv) { my $c = $srv->accept or next; $c->blocking(0); $sel->add($c); $buf{$c} = ''; $at{$c} = [$c, time]; next }
    my $n = sysread($s, my $x, 65536); my $end = 0;
    if ($n) {
      $buf{$s} .= $x; $at{$s}[1] = time;
      if ((my $i = index($buf{$s}, "\r\n\r\n")) >= 0) {
        my @l = split /\r\n/, substr($buf{$s}, 0, $i); my ($m, $u) = split / /, shift(@l) // '';
        my %h = map { /^([^:]+):\s*(.*)$/ ? (lc $1 => $2) : () } @l; my $len = ($h{'content-length'} // 0) =~ /^(\d{1,8})$/ ? $1 : 0;
        if ($len > 2_000_000) { $end = 1 }
        elsif (length($buf{$s}) >= $i + 4 + $len) { eval { handle($s, $m // '', $u // '', \%h, substr($buf{$s}, $i + 4, $len)) }; warn $@ if $@; $end = 1 }
      } elsif (length $buf{$s} > 65536) { $end = 1 }
    } else { $end = 1 unless !defined $n && $!{EAGAIN} }
    if ($end) { $sel->remove($s); delete $buf{$s}; delete $at{$s}; close $s }
  }
  for my $k (keys %at) { my ($c, $t) = @{ $at{$k} }; if (time - $t > 20) { $sel->remove($c); delete $buf{$k}; delete $at{$k}; close $c } }
}
