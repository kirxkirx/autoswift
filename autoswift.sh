#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later

AUTOSWIFT_VERSION="0.1.0"

autoswift_usage() {
 cat <<'EOF'
Usage: autoswift.sh [OPTIONS]

Process Swift observations found in the current directory.

Options:
  --non-interactive  Never prompt or open DS9; require saved XRT answers.
  --xrt-only         Skip UVOT processing and UVOT CALDB checks.
  --offline          Disable optional LAB, NED, and WebPIMMS queries.
  --stack yes|no     Build or skip stacked XRT products without prompting.
  --mode auto|pc|wt  Select the longer usable mode, or require PC/WT.
  --strict           Return a nonzero status if any observation fails.
  --help              Show this help and exit.
  --version           Show the version and exit.

Machine paths may be exported in the environment or in $HOME/.autoswiftrc.
Scientific settings are read from ./autoswift_target.conf.
EOF
}

autoswift_error() {
 echo "ERROR: $*" >> /dev/stderr
}

autoswift_flag_is_enabled() {
 case "${1:-}" in
  1|yes|YES|true|TRUE|on|ON) return 0 ;;
  *) return 1 ;;
 esac
}

CLI_NON_INTERACTIVE=""
CLI_XRT_ONLY=""
CLI_OFFLINE=""
CLI_STACK=""
CLI_XRT_MODE=""
CLI_STRICT=""
while [ $# -gt 0 ];do
 case "$1" in
  --non-interactive) CLI_NON_INTERACTIVE=1 ; shift ;;
  --xrt-only) CLI_XRT_ONLY=1 ; shift ;;
  --offline) CLI_OFFLINE=1 ; shift ;;
  --strict) CLI_STRICT=1 ; shift ;;
  --stack)
   if [ $# -lt 2 ];then autoswift_error "--stack requires yes or no" ; exit 2 ;fi
   case "$2" in
    yes|no) CLI_STACK="$2" ;;
    *) autoswift_error "--stack requires yes or no" ; exit 2 ;;
   esac
   shift 2
   ;;
  --mode)
   if [ $# -lt 2 ];then autoswift_error "--mode requires auto, pc, or wt" ; exit 2 ;fi
   case "$2" in
    auto|pc|wt|AUTO|PC|WT) CLI_XRT_MODE="$2" ;;
    *) autoswift_error "--mode requires auto, pc, or wt" ; exit 2 ;;
   esac
   shift 2
   ;;
  -h|--help) autoswift_usage ; exit 0 ;;
  --version) echo "autoswift $AUTOSWIFT_VERSION" ; exit 0 ;;
  --) shift ; break ;;
  -*) autoswift_error "unknown option: $1" ; autoswift_usage >> /dev/stderr ; exit 2 ;;
  *) autoswift_error "unexpected positional argument: $1" ; autoswift_usage >> /dev/stderr ; exit 2 ;;
 esac
done
if [ $# -gt 0 ];then
 autoswift_error "unexpected positional argument: $1"
 exit 2
fi

AUTOSWIFT_SCRIPT_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
export AUTOSWIFT_SCRIPT_DIR

##### Optional machine-specific configuration #####
# This file is trusted shell code. It is intended only for machine paths and
# runtime flags; target-specific scientific values belong in the target config.
if [ -s "$HOME/.autoswiftrc" ];then
 . "$HOME/.autoswiftrc"
fi

# Command-line flags take precedence over environment/config-file values.
if [ -n "$CLI_NON_INTERACTIVE" ];then AUTOSWIFT_NON_INTERACTIVE="$CLI_NON_INTERACTIVE" ;fi
if [ -n "$CLI_XRT_ONLY" ];then AUTOSWIFT_XRT_ONLY="$CLI_XRT_ONLY" ;fi
if [ -n "$CLI_OFFLINE" ];then AUTOSWIFT_OFFLINE="$CLI_OFFLINE" ;fi
if [ -n "$CLI_STACK" ];then AUTOSWIFT_STACK="$CLI_STACK" ;fi
if [ -n "$CLI_XRT_MODE" ];then AUTOSWIFT_XRT_MODE="$CLI_XRT_MODE" ;fi
if [ -n "$CLI_STRICT" ];then AUTOSWIFT_STRICT="$CLI_STRICT" ;fi

case "${AUTOSWIFT_STACK:-}" in
 ""|yes|no) ;;
 *) autoswift_error "AUTOSWIFT_STACK must be yes or no" ; exit 2 ;;
esac
case "${AUTOSWIFT_XRT_MODE:-}" in
 ""|auto|pc|wt|AUTO|PC|WT) ;;
 *) autoswift_error "AUTOSWIFT_XRT_MODE must be auto, pc, or wt" ; exit 2 ;;
esac

# XRT event-grade defaults are mode-specific. A configured FILTER_GRADE still
# overrides both modes (for example, FILTER_GRADE=0 for optical-loading checks).
export XRT_PC_FILTER_GRADE="${XRT_PC_FILTER_GRADE:-0-12}"
export XRT_WT_FILTER_GRADE="${XRT_WT_FILTER_GRADE:-0-2}"
export XSPEC_STAT="${XSPEC_STAT:-cstat}"
######## To restrict the energy range for analysis you want to change ALL TREE variables
# This restricts the spectral fitting range
#export XSPEC_IGNORE_ENERGY_RANGE="ignore **-0.3 10.2-**"
export XSPEC_IGNORE_ENERGY_RANGE="${XSPEC_IGNORE_ENERGY_RANGE:-ignore **-0.3 10.0-**}"
# This DOES NOT restrict the count rate estimates
export GRPPHA_FLAG_BAD_CHANNELS="${GRPPHA_FLAG_BAD_CHANNELS:-bad 0-29}"
# This should restrict the energy range for the count rate estimates
#export XSELECT_GOOD_PHA_RANGE="filter pha_cutoff 30 1000"
########
#
XRTPIPELINE_OBSMODE="${XRTPIPELINE_OBSMODE:-obsmode=POINTING}"
XRTPIPELINE_DATAMODE="${XRTPIPELINE_DATAMODE:-}"
#XRTPIPELINE_DATAMODE="datamode=PC"

#
UVOT_APERTURE="${UVOT_APERTURE:-5}"

# drop very short XRT observations (WT data in AUTO mode mostly)
export MIN_XRT_EXPOSURE_TIME_SEC="${MIN_XRT_EXPOSURE_TIME_SEC:-100}"

#### Internal stuff
export GOT_XRT_ANSWER_FOR_OBSID="0"

if [ ! -s "$AUTOSWIFT_SCRIPT_DIR/lib/autoswift_xrt_mode.sh" ];then
 echo "ERROR: cannot find $AUTOSWIFT_SCRIPT_DIR/lib/autoswift_xrt_mode.sh" >> /dev/stderr
 exit 1
fi
. "$AUTOSWIFT_SCRIPT_DIR/lib/autoswift_xrt_mode.sh"

##### Initialize an existing HEASoft installation #####
if [ -z "${HEADAS:-}" ] && [ -n "${CONDA_PREFIX:-}" ] && [ -d "$CONDA_PREFIX/heasoft" ];then
 export HEADAS="$CONDA_PREFIX/heasoft"
fi
if [ -z "${HEADAS:-}" ];then
 autoswift_error "HEADAS is not set; initialize HEASoft or set it in $HOME/.autoswiftrc"
 exit 1
fi

if ! command -v xrtpipeline >/dev/null 2>&1;then
 if [ -r "$HEADAS/headas.sh" ];then
  . "$HEADAS/headas.sh"
 elif [ -r "$HEADAS/headas-init.sh" ];then
  . "$HEADAS/headas-init.sh"
 elif command -v heainit.sh >/dev/null 2>&1;then
  . "$(command -v heainit.sh)"
 fi
fi
if ! command -v xrtpipeline >/dev/null 2>&1;then
 autoswift_error "cannot find xrtpipeline after initializing HEADAS=$HEADAS"
 exit 1
fi
echo "Using HEADAS=$HEADAS"

if [ -z "${CALDB:-}" ];then
 autoswift_error "CALDB is not set; configure a local or remote CALDB"
 exit 1
fi
case "$CALDB" in
 http://*|https://*) ;;
 *)
  if [ -z "${CALDBCONFIG:-}" ];then CALDBCONFIG="$CALDB/software/tools/caldb.config" ;fi
  if [ -z "${CALDBALIAS:-}" ];then CALDBALIAS="$CALDB/software/tools/alias_config.fits" ;fi
  export CALDBCONFIG CALDBALIAS
  if [ -r "$CALDB/software/tools/caldbinit.sh" ];then
   . "$CALDB/software/tools/caldbinit.sh"
  fi
  ;;
esac
if [ -z "${CALDBCONFIG:-}" ] || [ ! -r "$CALDBCONFIG" ];then
 autoswift_error "CALDBCONFIG must name a readable local caldb.config file"
 exit 1
fi
if [ -z "${CALDBALIAS:-}" ] || [ ! -r "$CALDBALIAS" ];then
 autoswift_error "CALDBALIAS must name a readable local alias_config.fits file"
 exit 1
fi
export CALDB CALDBCONFIG CALDBALIAS

export TOPDIR="$(pwd -P)"

# Give this script instance its OWN HEASoft parameter-file directory, so that
# several copies of the script can safely run at the same time in different
# data directories. With the default shared $HOME/pfiles the concurrent
# instances race on the same .par files, which leads to errors like
# 'Can't stat user parameter file ~/pfiles/extractor.par' and to parameter
# values (e.g. file paths) leaking from one run into another.
# The tasks seed missing .par files from the read-only HEASoft system pfiles.
HEADAS_SYSPFILES="${HEADAS_SYSPFILES:-$HEADAS/syspfiles}"
if [ ! -d "$HEADAS_SYSPFILES" ] && [ -d "$HEADAS/../syspfiles" ];then
 HEADAS_SYSPFILES="$HEADAS/../syspfiles"
fi
if [ ! -d "$HEADAS_SYSPFILES" ];then
 autoswift_error "cannot find HEASoft system parameter files below HEADAS=$HEADAS"
 exit 1
fi
AUTOSWIFT_PFILES_DIR=`mktemp -d "${TMPDIR:-/tmp}/autoswift_pfiles_XXXXXX"`
if [ $? -ne 0 ] || [ -z "$AUTOSWIFT_PFILES_DIR" ];then
 echo "ERROR: cannot create a temporary PFILES directory" >> /dev/stderr
 exit 1
fi
export PFILES="$AUTOSWIFT_PFILES_DIR;$HEADAS_SYSPFILES"
echo "Using the private HEASoft parameter directory PFILES=$PFILES"
# Remove the private parameter directory when the script exits
# (also on Ctrl+C and termination signals)
trap "rm -rf '$AUTOSWIFT_PFILES_DIR'" EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# When running non-interactively (stdin is not a terminal) there is no /dev/tty,
# and any HEASoft task that tries to print a parameter prompt would die with
# 'Unable to redirect prompts to the /dev/tty'. Send the prompt TEXT to
# /dev/null instead (the tasks still read the answers from their stdin), so
# batch re-runs (fully driven by autoswift_target.conf and
# autoswift_obsid_xrt_answers.txt) work.
# Do NOT set HEADASNOQUERY here - it would make the tasks ignore the answers
# this script feeds them via stdin and use stale parameter-file values instead.
if [ ! -t 0 ] || autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}";then
 export HEADASPROMPT=/dev/null
fi


# CFITSIO's example utility listhead is not included in every HEASoft package.
# ftlist emits the keyword-card layout consumed by the historical parsers.
if ! command -v listhead >/dev/null 2>&1;then
 if ! command -v ftlist >/dev/null 2>&1;then
  echo "ERROR: cannot find either listhead or the HEASoft ftlist task" >> /dev/stderr
  exit 1
 fi
 function listhead {
  if [ $# -ne 1 ];then
   echo "Usage: listhead FITS_FILE" >> /dev/stderr
   return 2
  fi
  ftlist "$1" K
 }
fi

### Some pre-run checks
if ! caldbinfo INST SWIFT XRT;then
 echo "ERROR: problem running  caldbinfo INST SWIFT XRT" >> /dev/stderr
 exit 1
fi
if ! autoswift_flag_is_enabled "${AUTOSWIFT_XRT_ONLY:-}";then
 if ! caldbinfo INST SWIFT UVOTA;then
  echo "ERROR: problem running caldbinfo INST SWIFT UVOTA" >> /dev/stderr
  exit 1
 fi
fi

## Remove old output
for i in autoswift__uvot_*.dat autoswift__xrt_*.dat ;do
 if [ -f $i ];then
  rm -f $i
 fi
done
printf 'obsid\tmode\texposure_s\tevent_file\tgrade\tregion_file\texposure_map\n' > "$TOPDIR/autoswift__xrt_selected_modes.tsv"

function compile_C_module {
 echo "
#include <stdio.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <libgen.h> // for basename()

int main(int argc,char **argv){
 if( argc<5 ){
  fprintf(stderr,\"Usage: %s OBSERVED_MAG ERR BAND E(B-V)\nEample: %s 18.61 0.15 UVW1 0.011\",argv[0],argv[0]);
  return 1;
 }
 double mag = atof(argv[1]);
 double mag_err = atof(argv[2]);
 double EBmV=atof(argv[4]);
 double Rv=3.1;
 double A,a,b;
 double c_m_sec = 299792458; /* speed of light m/sec */
 //
 double lambda_eff,nu,flux_convertion_factor,Zpt,flux,flux_max,flux_min; 
 //
 int band_id=0; // 0 - unknown band; 1 - known band
 /* 
      Set filter parameters in the fllowing lines.
 
            Zero_mag_flux * W/m^2/Hz->erg/sec/cm^2/Hz  */

 if( strlen(argv[3])<3 ){
  if( band_id==0 && 0==strncmp(\"V\",argv[3], strlen(argv[3]) ) ){
   lambda_eff = 0.5402 * 1e-6; /* micron to meter */
   nu = c_m_sec/lambda_eff;
   flux_convertion_factor = 2.614e-16 * c_m_sec*1e10/(nu*nu);
   Zpt = 17.89;
   a = 1.0015; b = 0.0126;
   band_id=1;
  }
  if( band_id==0 && 0==strncmp(\"B\",argv[3], strlen(argv[3]) ) ){
   lambda_eff = 0.4329 * 1e-6; /* micron to meter */
   nu = c_m_sec/lambda_eff;
   flux_convertion_factor = 1.472e-16 * c_m_sec*1e10/(nu*nu);
   Zpt = 19.11;
   a = 0.9994; b = 1.0171;
   band_id=1;
  } 
  if( band_id==0 && 0==strncmp(\"U\",argv[3], strlen(argv[3]) ) ){
   lambda_eff = 0.3501 * 1e-6; /* micron to meter */
   nu = c_m_sec/lambda_eff;
   flux_convertion_factor = 1.63e-16 * c_m_sec*1e10/(nu*nu);
   Zpt = 18.34;
   a = 0.9226; b = 2.1019;
   band_id=1;
  }
 }
 if( band_id==0 && 0==strncmp(\"UVW1\",argv[3], strlen(argv[3]) ) ){
  lambda_eff = 0.2634 * 1e-6; /* micron to meter */
  nu = c_m_sec/lambda_eff;
  //flux_convertion_factor = 4.3e-16 * c_m_sec*1e10/(nu*nu);
  flux_convertion_factor = 4.0e-16 * c_m_sec*1e10/(nu*nu);
  Zpt = 17.49;
  a = 0.4346; b = 5.3286;
  band_id=1;
 }
 if( band_id==0 && 0==strncmp(\"UVM2\",argv[3], strlen(argv[3]) ) ){
  lambda_eff = 0.2231 * 1e-6; /* micron to meter */
  nu = c_m_sec/lambda_eff;
  //flux_convertion_factor = 7.5e-16 * c_m_sec*1e10/(nu*nu);
  flux_convertion_factor = 8.5e-16 * c_m_sec*1e10/(nu*nu);
  Zpt = 16.82;
  a = 0.0773; b = 9.1784;
  band_id=1;
 }
 if( band_id==0 && 0==strncmp(\"UVW2\",argv[3], strlen(argv[3]) ) ){
  lambda_eff = 0.2030 * 1e-6; /* micron to meter */
  nu = c_m_sec/lambda_eff;
  //flux_convertion_factor = 6.0e-16 * c_m_sec*1e10/(nu*nu);
  flux_convertion_factor = 6.2e-16 * c_m_sec*1e10/(nu*nu);
  Zpt = 17.35;
  a = -0.0581; b = 8.4402;
  band_id=1;
 }
 
 if( band_id==0 ){
  fprintf(stderr,\"ERROR: unknown band %s\n\",argv[3]);
  return 1;
 }
 
 A=EBmV*(a*Rv+b); // extinction in this band
 mag=mag-A; // apply extinction correction
 
 // --------------------------------------------------------- //
 
 if( 0==strcmp(\"UVOT2ergcm2sA_wavelength_Poole2008\",basename(argv[0])) ){
  // https://en.wikipedia.org/wiki/Planck%27s_law
  flux_convertion_factor=flux_convertion_factor*(nu*nu)/(c_m_sec*1e10);
 }
 
 // pow(10,0.4*(Zpt-mag)) is the XRT count rate
 // We need to multiply it by the flux conversion factor to get the flux
 flux = flux_convertion_factor * pow(10,0.4*(Zpt-mag));
 flux_max = flux_convertion_factor * pow(10,0.4*(Zpt-mag-mag_err));
 flux_min = flux_convertion_factor * pow(10,0.4*(Zpt-mag+mag_err));

 if( 0==strcmp(\"UVOT2ergcm2sA_wavelength_Poole2008\",basename(argv[0])) ){
  fprintf(stdout,\"%7.2lf  %lg  %lg\n\", 1e10*c_m_sec/nu, flux, fabs(flux_max-flux_min)/2.0  );
 }
 else{
  fprintf(stdout,\"%lg  %lg  %lg\n\",nu,flux*pow(10,23)*pow(10,6),( fabs(flux_max-flux_min)/2.0 )*pow(10,23)*pow(10,6));
 }
  
 return 0;
}
" > UVOT2microJy_Poole2008.c
 gcc -Wall -o UVOT2microJy_Poole2008 UVOT2microJy_Poole2008.c -lm
 if [ $? -ne 0 ];then
  echo "ERROR compiling the C module" >> /dev/stderr
  return 1
 fi
 if [ ! -x UVOT2microJy_Poole2008 ];then
  echo "ERROR 2 compiling the C module" >> /dev/stderr
  return 1
 fi
 if [ -f UVOT2ergcm2sA_wavelength_Poole2008 ];then
  rm -f UVOT2ergcm2sA_wavelength_Poole2008
 fi
 ln -s UVOT2microJy_Poole2008 UVOT2ergcm2sA_wavelength_Poole2008
 return 0
}

function get_E_BmV {
 # An EBmV value set in autoswift_target.conf overrides the NED query
 # (the NED value is the full line-of-sight Galactic reddening, which
 #  often overestimates the actual reddening of a Galactic source)
 if [ ! -z "$EBmV" ];then
  BmV="$EBmV"
  export BmV
  echo "E(B-V)=$BmV -- adopted from EBmV set in autoswift_target.conf (NED query skipped)"
  return 0
 fi
 if autoswift_flag_is_enabled "${AUTOSWIFT_OFFLINE:-}";then
  echo "ERROR: EBmV must be set in autoswift_target.conf when --offline is used" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_RA" ];then
  echo "ERROR: OBJ_RA is not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_DEC" ];then
  echo "ERROR: OBJ_DEC is not set" >> /dev/stderr
  return 1
 fi
 command -v skycoor &>/dev/null
 if [ $? -ne 0 ];then
  echo "ERROR: please install skycoor from WCSTools" >> /dev/stderr
  return 1
 fi
 local STR
 STR=`skycoor -j "$OBJ_RA" "$OBJ_DEC" J2000`
 RA_HMS=`echo $STR | awk '{print $1}'`
 RA_HMS=${RA_HMS//":"/"+"}
 DEC_HMS=`echo $STR | awk '{print $2}'`
 DEC_HMS=${DEC_HMS//":"/"+"}
 STR=`curl --silent "https://ned.ipac.caltech.edu/cgi-bin/calc?in_csys=Equatorial&in_equinox=J2000.0&obs_epoch=2000.0&lon=$RA_HMS&lat=$DEC_HMS&pa=0.0&out_csys=Equatorial&out_equinox=J2000.0" | grep Landolt | grep -e ' B ' -e ' V '`
 A_B=`echo "$STR" | head -n1 | awk '{print $4}'`
 A_V=`echo "$STR" | tail -n1 | awk '{print $4}'`
 BmV=`echo "$A_B-$A_V" | bc -ql`
 export BmV
 echo "$STR
 A_B=$A_B  A_V=$A_V   E(B-V)=$BmV"
 echo "$STR" > get_E_BmV.tmp
 return 0
}

function uvot_get_midexp_time {
 if [ -z "$1" ];then
  echo "ERROR: no input FITS file specified" >> /dev/stderr
  return 1
 fi
 INPUTFILE="$1"
 if [ ! -s "$INPUTFILE" ];then
  echo "ERROR: cannot open the input FITS file" >> /dev/stderr
  return 1
 fi
 command -v listhead &>/dev/null
 if [ $? -ne 0 ];then
  echo "ERROR: please install  listhead  from CFITSIO" >> /dev/stderr
  return 1
 fi 
 
 for INPUTDATE in `listhead "$INPUTFILE" |grep 'DATE-OBS=' | grep -v 'HISTORY' | awk '{print $2}' FS="'"` ;do
  date -u -d "$INPUTDATE" +%s
 done | sort -n | head -n1 > "$INPUTFILE".start_unixsec
 for INPUTDATE in `listhead "$INPUTFILE" |grep 'DATE-END=' | grep -v 'HISTORY' | awk '{print $2}' FS="'"` ;do
  date -u -d "$INPUTDATE" +%s
 done | sort -n | tail -n1 > "$INPUTFILE".stop_unixsec
 
 START_UNIXSEC=`cat "$INPUTFILE".start_unixsec`
 STOP_UNIXSEC=`cat "$INPUTFILE".stop_unixsec`
 export MIDEXP_UNIXSEC=`echo "$START_UNIXSEC+($STOP_UNIXSEC-$START_UNIXSEC)/2" | bc -ql | awk '{printf "%.0f",$1}'`
 export MIDEXP_JD=`echo "$MIDEXP_UNIXSEC/86400+2440587.5" | bc -ql | awk '{printf "%.2f",$1}'`
 # Determine fraction of the day
 export MIDEXP_YEAR=`date --utc --date "@$MIDEXP_UNIXSEC" +%Y`
 export MIDEXP_MONTH=`date --utc --date "@$MIDEXP_UNIXSEC" +%m`
 export MIDEXP_DAY=`date --utc --date "@$MIDEXP_UNIXSEC" +%d`
 export MIDEXP_HOUR=`date --utc --date "@$MIDEXP_UNIXSEC" +%H`
 export MIDEXP_MINUTE=`date --utc --date "@$MIDEXP_UNIXSEC" +%M`
 export MIDEXP_SECOND=`date --utc --date "@$MIDEXP_UNIXSEC" +%S`
 export MIDEXP_DAYFRACTION=`echo "$MIDEXP_DAY+$MIDEXP_HOUR/24.0+$MIDEXP_MINUTE/(24*60)+$MIDEXP_SECOND/(24*60*60)" | bc -ql | awk '{printf "%06.3f",$1}'`
 export MIDEXP_STRING_DAYFRACTION=`echo "$MIDEXP_YEAR-$MIDEXP_MONTH-$MIDEXP_DAYFRACTION"`
 #
 return 0
}

function process_uvot_images {
# TOPDIR=$PWD
 if [ -z "$1" ];then
  echo "ERROR in process_uvot_images(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 if [ ! -d $OBSID ] && [ ! -L $OBSID ] ;then
  echo "ERROR in process_uvot_images(): $OBSID is not a directory or symlink  PWD=$PWD !" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_RA" ];then
  echo "ERROR in process_uvot_images(): OBJ_RA is not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_DEC" ];then
  echo "ERROR in process_uvot_images(): OBJ_DEC is not set" >> /dev/stderr
  return 1
 fi
 for UVOTIMAGE in $OBSID/uvot/image/sw"$OBSID"u??_sk.img* ;do
  if [ ! -f $UVOTIMAGE ];then
   echo "ERROR in process_uvot_images(): no UVOT images found" >> /dev/stderr
   return 1
  fi
 done
 echo "Processing UVOT images $OBSID" >> /dev/stderr
 for UVOTIMAGE in $OBSID/uvot/image/sw"$OBSID"u??_sk.img* ;do
  cp $UVOTIMAGE "$OBSID"_lev2/
 done
 cd "$OBSID"_lev2
 #
 for UVOTIMAGE in sw"$OBSID"u??_sk.img.gz ;do
  gunzip $UVOTIMAGE
 done
 #
 # HACK
# echo "fk5;circle($OBJ_RA,$OBJ_DEC,10\")" > src_uvot.reg
 # The normal UVOT source extraction region
 #echo "fk5;circle($OBJ_RA,$OBJ_DEC,5\")" > src_uvot.reg
 echo "fk5;circle($OBJ_RA,$OBJ_DEC,$UVOT_APERTURE\")" > src_uvot.reg
# No idea why this shit is not working!
# export UVOT_BACKGROUND_INNER_RADIUS=7
# export UVOT_BACKGROUND_OUTER_RADIUS=20
# if [ -z "$FORCE_UVOT_BACKGROUND_INNER_RADIUS" ];then
  # fall back to the default radii so bck_uvot.reg is always valid, even when
  # FORCE_UVOT_BACKGROUND_OUTER_RADIUS is deliberately emptied in
  # autoswift_target.conf to trigger the interactive ds9 inspection below
  UVOT_BACKGROUND_INNER_RADIUS="${FORCE_UVOT_BACKGROUND_INNER_RADIUS:-7}"
# fi
# if [ -z "$FORCE_UVOT_BACKGROUND_OUTER_RADIUS" ];then
  UVOT_BACKGROUND_OUTER_RADIUS="${FORCE_UVOT_BACKGROUND_OUTER_RADIUS:-20}"
# fi
# if [ -z "$UVOT_BACKGROUND_INNER_RADIUS" ];then
#  echo "ERROR UVOT_BACKGROUND_INNER_RADIUS is not set!"
#  exit 1
# fi
# if [ -z "$UVOT_BACKGROUND_OUTER_RADIUS" ];then
#  echo "ERROR UVOT_BACKGROUND_OUTER_RADIUS is not set!"
#  exit 1
# fi
 echo "fk5;annulus($OBJ_RA,$OBJ_DEC,$UVOT_BACKGROUND_INNER_RADIUS\",$UVOT_BACKGROUND_OUTER_RADIUS\")" > bck_uvot.reg
# if [ -z "$FORCE_UVOT_BACKGROUND_OUTER_RADIUS" ];then
#  echo "fk5;annulus($OBJ_RA,$OBJ_DEC,7\",20\")" > bck_uvot.reg
# else
#  echo "fk5;annulus($OBJ_RA,$OBJ_DEC,7\",$FORCE_UVOT_BACKGROUND_OUTER_RADIUS\")" > bck_uvot.reg
# fi
 #
 UVOT_RESULTS_TEXT=""
 UVOT_RESULTS_TEXT_ABmag=""
 #
 get_E_BmV
 if [ $? -ne 0 ];then
  echo "ERROR getting E(B-V)" >> /dev/stderr
  BmV=0
 fi
 #
 compile_C_module
 #
 for UVOTIMAGE in sw"$OBSID"u??_sk.img ;do
  # Skip grism images (ugu = UV grism, ugv = V grism) that match the u?? glob
  # but cannot be photometered with uvotsource
  case "$UVOTIMAGE" in
   *ugu_sk.img|*ugv_sk.img)
    echo "WARNING: skipping the grism image $UVOTIMAGE" >> /dev/stderr
    continue
    ;;
  esac
  uvot_get_midexp_time $UVOTIMAGE
  if [ $? -ne 0 ];then
   # do not let a stale MIDEXP_JD from the previous image be attached to this one
   echo "WARNING: cannot get the mid-exposure time of $UVOTIMAGE - skipping this image!" >> /dev/stderr
   continue
  fi
  uvotimsum infile=$UVOTIMAGE outfile=sum_"$UVOTIMAGE"
  if [ ! -s sum_"$UVOTIMAGE" ];then
   echo "WARNING: uvotimsum did not create sum_$UVOTIMAGE (no aspect-corrected HDUs to sum?) - skipping this image!" >> /dev/stderr
   continue
  fi
  if [ -z "$FORCE_UVOT_BACKGROUND_OUTER_RADIUS" ];then
   if autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ ! -t 0 ];then
    echo "ERROR: a UVOT background radius is required in non-interactive mode" >> /dev/stderr
    return 1
   fi
   echo "Inspect the background extraction region and save changes to bck_uvot.reg if necessary!"
   ds9 sum_"$UVOTIMAGE" -region bck_uvot.reg
  else
   echo "WARNING: using the pre-defined outer radius for the background aperture!"
  fi
  echo "sum_$UVOTIMAGE
src_uvot.reg
bck_uvot.reg
3
NONE
" | uvotsource > sum_"$UVOTIMAGE".uvotsource
  FILTER=`cat sum_"$UVOTIMAGE".uvotsource | grep Filter | awk '{print $2}'`
  export FILTER
  # check if we have a detection
  UVOTDETECTION="no"
  cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'Vega system' | grep --quiet 'Source: >'
  if [ $? -eq 0 ];then
   # non-detection
   MAGERR=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'Vega system' | tail -n1  |awk '{print $2$3}'`
   MAGERR_ABmag=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'AB system' | tail -n1  |awk '{print $2$3}'`
   UVOTDETECTION="no"
   #UVOTDETECTIONSYMBOL='>'
  else
   # detection
   MAGERR=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'Vega system' | tail -n1  |awk '{print $2"  "$4}'`
   MAGERR_ABmag=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'AB system' | tail -n1  |awk '{print $2"  "$4}'`
   UVOTDETECTION="yes"
   #UVOTDETECTIONSYMBOL=''
  fi
  export MAGERR
  export UVOTDETECTION
  #export UVOTDETECTIONSYMBOL
  # A saturated source or a failed uvotsource run may leave the magnitude
  # empty or reduce it to a bare '<' - skip such images instead of writing
  # broken lines to the result files
  if [ -z "$FILTER" ];then
   echo "WARNING: cannot get the filter name from sum_$UVOTIMAGE.uvotsource - skipping this image!" >> /dev/stderr
   continue
  fi
  echo "$MAGERR" | grep --quiet '[0-9]'
  if [ $? -ne 0 ];then
   echo "WARNING: cannot extract a magnitude from sum_$UVOTIMAGE.uvotsource (MAGERR='$MAGERR') - skipping this image!" >> /dev/stderr
   continue
  fi
  
  UVOTSOURCE_FREQREF=`cat sum_"$UVOTIMAGE".uvotsource | grep 'mJy' | sed 's: x 10^:e:g' | awk '{print $6}'`
  UVOTSOURCE_FLUX=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'mJy' | tail -n1 | awk '{print $2}'`
  UVOTSOURCE_FLUXERR=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'mJy' | tail -n1 | awk '{print $4}'`
  UVOTSOURCE_FACTOR=`cat sum_"$UVOTIMAGE".uvotsource | grep -A1 'mJy' | tail -n1 | awk '{print $10}'`
  UVOTSOURCE_FACTOR=${UVOTSOURCE_FACTOR/"10^"/e}
  
  UVOT_RESULTS_TEXT="$UVOT_RESULTS_TEXT
 $MIDEXP_JD  $FILTER  $MAGERR"
  UVOT_RESULTS_TEXT_ABmag="$UVOT_RESULTS_TEXT_ABmag
 $MIDEXP_JD  $FILTER  $MAGERR_ABmag"
 
  if [ "$UVOTDETECTION" == "yes" ];then
   echo "$UVOTSOURCE_FREQREF  $UVOTSOURCE_FLUX$UVOTSOURCE_FACTOR $UVOTSOURCE_FLUXERR$UVOTSOURCE_FACTOR" >> planck.dat
   ./UVOT2microJy_Poole2008 $MAGERR $FILTER $BmV >> planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat
   ./UVOT2ergcm2sA_wavelength_Poole2008 $MAGERR $FILTER $BmV >> planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat
   echo "$FILTER" | grep --quiet 'UV'
   if [ $? -eq 0 ];then
    ./UVOT2ergcm2sA_wavelength_Poole2008 $MAGERR $FILTER $BmV >> planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat
   fi
  fi
 
  echo "$MIDEXP_JD  $MAGERR  $OBSID" >> $TOPDIR/autoswift__uvot_$FILTER.dat 
  
  echo "$MIDEXP_JD  $MAGERR_ABmag  $OBSID" >> $TOPDIR/autoswift__uvot"_ABmag"_$FILTER.dat
 
 done
 #echo "#  JD(TT)    Band   Mag.  Err." > uvot_results_Vega.txt
 echo "   JD        Band   Mag.  Err." > uvot_results_Vega.txt
 #     2451123.45  UVW1  18.00  0.10
 echo "$UVOT_RESULTS_TEXT" | grep "W2 " | sed 's: >:>:g' >> uvot_results_Vega.txt
 echo "$UVOT_RESULTS_TEXT" | grep "M2 " | sed 's: >:>:g' >> uvot_results_Vega.txt
 echo "$UVOT_RESULTS_TEXT" | grep "W1 " | sed 's: >:>:g' >> uvot_results_Vega.txt
 echo "$UVOT_RESULTS_TEXT" | grep " U " | sed 's: U :   U  :g' | sed 's: >:>:g' >> uvot_results_Vega.txt
 echo "$UVOT_RESULTS_TEXT" | grep " B " | sed 's: B :   B  :g' | sed 's: >:>:g' >> uvot_results_Vega.txt
 echo "$UVOT_RESULTS_TEXT" | grep " V " | sed 's: V :   V  :g' | sed 's: >:>:g' >> uvot_results_Vega.txt
 #
 echo "   JD        Band  MagAB  Err." > uvot_results_ABmag.txt
 #     2451123.45  UVW1  18.00  0.10
 echo "$UVOT_RESULTS_TEXT_ABmag" | grep "W2 " | sed 's: >:>:g' >> uvot_results_ABmag.txt
 echo "$UVOT_RESULTS_TEXT_ABmag" | grep "M2 " | sed 's: >:>:g' >> uvot_results_ABmag.txt
 echo "$UVOT_RESULTS_TEXT_ABmag" | grep "W1 " | sed 's: >:>:g' >> uvot_results_ABmag.txt
 echo "$UVOT_RESULTS_TEXT_ABmag" | grep " U " | sed 's: U :   U  :g' | sed 's: >:>:g' >> uvot_results_ABmag.txt
 echo "$UVOT_RESULTS_TEXT_ABmag" | grep " B " | sed 's: B :   B  :g' | sed 's: >:>:g' >> uvot_results_ABmag.txt
 echo "$UVOT_RESULTS_TEXT_ABmag" | grep " V " | sed 's: V :   V  :g' | sed 's: >:>:g' >> uvot_results_ABmag.txt
 # Planck fit
 N_LINES_FOR_PLANCK_FIT=0
 if [ -s planck.dat ];then
  N_LINES_FOR_PLANCK_FIT=`cat planck.dat | wc -l`
 fi
 if [ $N_LINES_FOR_PLANCK_FIT -gt 1 ];then
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
h=6.626070040e-34
c=299792458
k=1.38064852e-23
T=6000
A=2e10
I(x)=2*h*x**3/c**2*A/(exp(h*x/(k*T))-1)
fit I(x) 'planck.dat' using 1:2 via A
fit I(x) 'planck.dat' using 1:2 via A,T
fit I(x) 'planck.dat' using 1:2:3 via A,T
set output 'planck.eps'
set xlabel '{/Symbol n} [Hz]'
set ylabel 'F_{/Symbol n} [mJy]'
set xtics 2.e14
set xrange [5.0e14:1.6e15]
plot 'planck.dat' w e title '',I(x) title ''
" > planck.gnuplot
  gnuplot planck.gnuplot
  T_UVOTSOURCEFLUXES_NOEXTINCTION=`grep 'T               =' fit.log | tail -n1`
 else
  T_UVOTSOURCEFLUXES_NOEXTINCTION="T               = 0.0"
 fi
 export T_UVOTSOURCEFLUXES_NOEXTINCTION
 #
 if [ -f fit.log ];then
  rm -f fit.log
 fi
 if [ $N_LINES_FOR_PLANCK_FIT -gt 1 ];then 
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
h=6.626070040e-34
c=299792458
k=1.38064852e-23
T=6000
A=2e-28
# Frequency form
#I(x)=2*h*x**3/c**2*A/(exp(h*x/(k*T))-1)
# Wavelength form, input wavelength in A
I(x)=2*h*c**2/(x/1e10)**5*A/(exp(h*c/( (x/1e10)*k*T))-1)
fit I(x) 'planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A
fit I(x) 'planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A,T
fit I(x) 'planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2:3 via A,T
set output 'planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps'
set xlabel '{/Symbol l} [A]'
set ylabel 'F_{/Symbol l} [erg cm^{-2} s^{-1} A^{-1}]'
set title '$OBJNAME  $OBSDATE  $OBSID'
#set xtics 2.e14
#set xrange [5.0e14:1.6e15]
set format y '%g'
plot 'planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' w e pt 7 ps 1 title '',I(x) title sprintf(\"T = %2.0f000 K\",T/1000)
! convert -density 150 planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps  -background white -alpha remove  planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".png
" > planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  gnuplot planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  T_WAVELENGTH_EXTINCTIONCORRECTED=`grep 'T               =' fit.log | tail -n1`
 else
  T_WAVELENGTH_EXTINCTIONCORRECTED="T               = 0.0"
 fi
 export T_WAVELENGTH_EXTINCTIONCORRECTED
 #
 if [ -f fit.log ];then
  rm -f fit.log
 fi
 if [ $N_LINES_FOR_PLANCK_FIT -gt 1 ];then
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
h=6.626070040e-34
c=299792458
k=1.38064852e-23
T=6000
A=2e-28
# Frequency form
#I(x)=2*h*x**3/c**2*A/(exp(h*x/(k*T))-1)
# Wavelength form, input wavelength in A
I(x)=2*h*c**2/(x/1e10)**5*A/(exp(h*c/( (x/1e10)*k*T))-1)
fit I(x) 'planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A
fit I(x) 'planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A,T
fit I(x) 'planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2:3 via A,T
set output 'planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps'
set xlabel '{/Symbol l} [A]'
set ylabel 'F_{/Symbol l} [erg cm^{-2} s^{-1} A^{-1}]'
set title '$OBJNAME  $OBSDATE  $OBSID'
#set xtics 2.e14
#set xrange [5.0e14:1.6e15]
set format y '%g'
plot 'planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' w e pt 7 ps 1 title '',I(x) title sprintf(\"T = %2.0f000 K\",T/1000)
! convert -density 150 planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps  -background white -alpha remove  planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".png
" > planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  gnuplot planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  T_UVONLY_WAVELENGTH_EXTINCTIONCORRECTED=`grep 'T               =' fit.log | tail -n1`
 else
  T_UVONLY_WAVELENGTH_EXTINCTIONCORRECTED="T               = 0.0"
 fi
 export T_UVONLY_WAVELENGTH_EXTINCTIONCORRECTED
 #
 if [ ! -z "$REDSHIFT" ] && [ $N_LINES_FOR_PLANCK_FIT -gt 1 ] ;then
  if [ -f fit.log ];then
   rm -f fit.log
  fi
  #
  cat planck_UVonly_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat | awk "{print \$1/(1+$REDSHIFT)\" \"\$2\" \"\$3}" > planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat
  cat planck_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat | awk "{print \$1/(1+$REDSHIFT)\" \"\$2\" \"\$3}" > planck_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat
  #
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
h=6.626070040e-34
c=299792458
k=1.38064852e-23
T=6000
A=2e-28
# Frequency form
#I(x)=2*h*x**3/c**2*A/(exp(h*x/(k*T))-1)
# Wavelength form, input wavelength in A
I(x)=2*h*c**2/(x/1e10)**5*A/(exp(h*c/( (x/1e10)*k*T))-1)
fit I(x) 'planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A
fit I(x) 'planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A,T
fit I(x) 'planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2:3 via A,T
set output 'planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps'
set xlabel 'Rest frame {/Symbol l} [A]'
set ylabel 'F_{/Symbol l} [erg cm^{-2} s^{-1} A^{-1}]'
set title '$OBJNAME (z=$REDSHIFT)  $OBSDATE  $OBSID'
#set xtics 2.e14
#set xrange [5.0e14:1.6e15]
set format y '%g'
plot 'planck_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' w e pt 7 ps 1 title '',I(x) title sprintf(\"T = %2.0f000 K\",T/1000)
! convert -density 150 planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps  -background white -alpha remove  planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".png
" > planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  gnuplot planck_UVonly_redshifted_wavelength_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  T_UVONLY_REDSHIFTED_WAVELENGTH_EXTINCTIONCORRECTED=`grep 'T               =' fit.log | tail -n1`
  export T_UVONLY_REDSHIFTED_WAVELENGTH_EXTINCTIONCORRECTED
 fi
 #
 if [ -f fit.log ];then
  rm -f fit.log
 fi
 if [ $N_LINES_FOR_PLANCK_FIT -gt 1 ];then
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
h=6.626070040e-34
c=299792458
k=1.38064852e-23
T=6000
A=2e10
I(x)=2*h*x**3/c**2*A/(exp(h*x/(k*T))-1)
fit I(x) 'planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A
fit I(x) 'planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2 via A,T
fit I(x) 'planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' using 1:2:3 via A,T
set output 'planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps'
set xlabel '{/Symbol n} [Hz]'
set ylabel 'F_{/Symbol n} [{/Symbol m}Jy]'
set title '$OBJNAME  $OBSDATE  $OBSID'
set xtics 2.e14
set xrange [5.0e14:1.6e15]
plot 'planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".dat' w e pt 7 ps 1 title '',I(x) title sprintf(\"T = %2.0f000 K\",T/1000)
! convert -density 150 planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps  -background white -alpha remove  planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".png
" > planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  gnuplot planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".gnuplot
  T_EXTINCTIONCORRECTED=`grep 'T               =' fit.log | tail -n1`
 else
  T_EXTINCTIONCORRECTED="T               = 0.0"
 fi
 export T_EXTINCTIONCORRECTED
 #
 cd $TOPDIR
 return 0
}

function web_pimms {
 if [ -z "$LAB_NH" ];then
  echo "ERROR in web_pimms():  LAB_NH variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$XSPEC_NET_COUNTRATE_AND_ERR" ];then
  echo "ERROR in web_pimms():  XSPEC_NET_COUNTRATE_AND_ERR variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$GLOBAL_ENERGY_RANGE_LOW_KEV" ];then
  echo "ERROR in web_pimms():  GLOBAL_ENERGY_RANGE_LOW_KEV variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$GLOBAL_ENERGY_RANGE_HIGH_KEV" ];then
  echo "ERROR in web_pimms():  GLOBAL_ENERGY_RANGE_HIGH_KEV variable not set" >> /dev/stderr
  return 1
 fi
 
 #NETCOUNTRATE=`echo "$XSPEC_NET_COUNTRATE_AND_ERR" | awk '{print $1}'`
 # We take whatever is larger the limit value or the error value:
 NETCOUNTRATE=`echo "$XSPEC_NET_COUNTRATE_AND_ERR" | awk '{if ( $1 > $2 ) print $1 ; else print $2 }'`
 echo "web_pimms(): Out of #$XSPEC_NET_COUNTRATE_AND_ERR# we select $NETCOUNTRATE to put in webpimms"  >> /dev/stderr
 LAB_NH_E22=$LAB_NH"e22"
 WEBPIMMS_CURL_DATA="from=SWIFT%2FXRT%2FPC+Count+Rate&sat=FLUX&dummy=Examples+of+Common+FLUX+Input%2FOutput+Ranges&range=$GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV&etype=kev&orange=$GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV&otype=kev&flusso=$NETCOUNTRATE&nh=$LAB_NH_E22&red=none&nhi=none&model=Power+Law&gama=2&gamb=&gamc=&solar=1.0+Solar+Abundance&logt=&frame="
 echo "$WEBPIMMS_CURL_DATA" > curl_data.tmp
 #echo "##########" >> /dev/stderr
 #curl 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data @curl_data.tmp >> /dev/stderr
 #echo "##########" >> /dev/stderr
 echo "web_pimms(): command: curl 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data @curl_data.tmp" >> /dev/stderr
 WEBPIMMS_CURL_RESULT=`curl 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data @curl_data.tmp`
 if [ $? -ne 0 ];then
  echo "ERROR acessing WEBPIMMS" >> /dev/stderr
  return 1
 fi
 echo "$WEBPIMMS_CURL_RESULT" | grep --quiet 'PIMMS predicts a flux'
 if [ $? -ne 0 ];then
  echo "ERROR parsing WEBPIMMS HTML output"
  return 1
 fi
 #echo "web_pimms(): result: $WEBPIMMS_CURL_RESULT" >> /dev/stderr
 WEBPIMMS_UPPER_LIMIT=`echo "$WEBPIMMS_CURL_RESULT" | grep -A1 'Unabsorbed FLUX' | tail -n1 | awk '{print $11}'`
 echo "web_pimms(): Got reply: #$WEBPIMMS_UPPER_LIMIT#"  >> /dev/stderr
 # Make it look nicer
 WEBPIMMS_UPPER_LIMIT=`echo $WEBPIMMS_UPPER_LIMIT | awk '{printf "%.2g",$1}'`
 echo "web_pimms(): Reformatted reply: #$WEBPIMMS_UPPER_LIMIT#" >> /dev/stderr
 #
 export WEBPIMMS_UPPER_LIMIT

 ### Second run of WEBPIMMS with a different model
 ALTERNATIVE_WEBPIMMS_UPPER_LIMIT=`curl --silent 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data "from=SWIFT%2FXRT%2FPC+Count+Rate&sat=FLUX&dummy=Examples+of+Common+FLUX+Input%2FOutput+Ranges&range=$GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV&etype=kev&orange=$GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV&otype=kev&flusso=$NETCOUNTRATE&nh=3e20&red=none&nhi=none&model=Power+Law&gama=1.7&gamb=&gamc=&solar=1.0+Solar+Abundance&logt=&frame=" | grep -A1 'Unabsorbed FLUX' | tail -n1 | awk '{print $11}'`
 if [ $? -ne 0 ];then
  echo "ERROR acessing WEBPIMMS" >> /dev/stderr
  return 1
 fi
 # Make it look nicer
 ALTERNATIVE_WEBPIMMS_UPPER_LIMIT=`echo $ALTERNATIVE_WEBPIMMS_UPPER_LIMIT | awk '{printf "%.2g",$1}'`

 ### Third run of WEBPIMMS with an APEC model
 APEC_WEBPIMMS_CURL_DATA="from=SWIFT%2FXRT%2FPC+Count+Rate&sat=FLUX&dummy=Examples+of+Common+FLUX+Input%2FOutput+Ranges&range=$GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV&etype=kev&orange=$GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV&otype=kev&flusso=$NETCOUNTRATE&nh=$LAB_NH_E22&red=none&nhi=none&gama=&gamb=&gamc=&model=APEC&solar=1.0+Solar+Abundance&logt=7.40+%7C+2.1646&frame="
 echo "$APEC_WEBPIMMS_CURL_DATA" > curl_data_apec.tmp
 #echo "##########" >> /dev/stderr
 #curl 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data @curl_data_apec.tmp >> /dev/stderr
 #echo "##########" >> /dev/stderr
 echo "web_pimms(): command: curl 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data @curl_data_apec.tmp" >> /dev/stderr
 APEC_WEBPIMMS_CURL_RESULT=`curl 'https://heasarc.gsfc.nasa.gov/cgi-bin/Tools/w3pimms/w3pimms.pl' --data @curl_data_apec.tmp`
 if [ $? -ne 0 ];then
  echo "ERROR acessing WEBPIMMS" >> /dev/stderr
  return 1
 fi
 echo "$APEC_WEBPIMMS_CURL_RESULT" | grep --quiet 'PIMMS predicts a flux'
 if [ $? -ne 0 ];then
  echo "ERROR parsing WEBPIMMS HTML output"
  return 1
 fi
 #echo "web_pimms(): result: $APEC_WEBPIMMS_CURL_RESULT" >> /dev/stderr
 APEC_WEBPIMMS_UPPER_LIMIT=`echo "$APEC_WEBPIMMS_CURL_RESULT" | grep -A1 'Unabsorbed FLUX' | tail -n1 | awk '{print $11}'`
 echo "web_pimms(): Got reply: #$APEC_WEBPIMMS_UPPER_LIMIT#"  >> /dev/stderr
 # Make it look nicer
 APEC_WEBPIMMS_UPPER_LIMIT=`echo $APEC_WEBPIMMS_UPPER_LIMIT | awk '{printf "%.2g",$1}'`
 echo "web_pimms(): Reformatted reply: #$APEC_WEBPIMMS_UPPER_LIMIT#" >> /dev/stderr
 #
 export APEC_WEBPIMMS_UPPER_LIMIT
 
 

 return 0
}

function verbal_description {
 if [ -z "$GLOBAL_ENERGY_RANGE_LOW_KEV" ];then
  echo "ERROR in verbal_description():  GLOBAL_ENERGY_RANGE_LOW_KEV variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$GLOBAL_ENERGY_RANGE_HIGH_KEV" ];then
  echo "ERROR in verbal_description():  GLOBAL_ENERGY_RANGE_LOW_KEV variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$LAB_NH" ];then
  echo "ERROR in verbal_description():  LAB_NH variable not set" >> /dev/stderr
  return 1
 else
  NH_STR=`echo "$LAB_NH" | awk '{printf "%.2f",$1*100}'`
 fi
 if [ -z "$OBSID" ];then
  echo "ERROR in verbal_description():  OBSID variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJNAME" ];then
  echo "ERROR in verbal_description():  OBJNAME variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBSDATE" ];then
  echo "ERROR in verbal_description():  OBSDATE variable not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$XSPEC_EXPOSURE_TIME_SEC" ];then
  echo "ERROR in verbal_description():  XSPEC_EXPOSURE_TIME_SEC variable not set" >> /dev/stderr
  return 1
 else
  EXPOSURE_KS=`echo "$XSPEC_EXPOSURE_TIME_SEC" | awk '{printf "%.1f",$1/1000}'`
 fi
 if [ -z "$XSPEC_NET_COUNTRATE_AND_ERR" ];then
  echo "ERROR in verbal_description():  XSPEC_NET_COUNTRATE_AND_ERR variable not set" >> /dev/stderr
  return 1
 else
  NETCOUNT_STR=`echo "$XSPEC_NET_COUNTRATE_AND_ERR" | awk '{if ( $1 > 2*$2 ) printf "%.4f +/-%.4f",$1,$2 ;else printf "%.4f",$2 }'`
 fi
 if [ "yes" = "$XRT_ANSWER" ];then
  if [ -z "$XSPEC_PHOT_INDEX_ERR" ];then
   echo "ERROR in verbal_description():  XSPEC_PHOT_INDEX_ERR variable not set" >> /dev/stderr
   return 1
  else
   PHOTIND_STR=`echo $XSPEC_PHOT_INDEX_ERR | awk '{printf "%.2f ",$1}'`
   PHOTIND_STR=$PHOTIND_STR`echo $XSPEC_PHOT_INDEX_ERR | awk '{printf "+/-%.2f",$2}'`
   if [ "$NH_LEAVE_FREE" = "yes" ];then
    XSPEC_NH_STR=`echo "$XSPEC_NH_ERR" | awk '{printf "%.1f +/-%.1f",$1*100,$2*100}'`
   fi
  fi
  if [ -z "$XSPEC_UNABSORBED_FLUX" ];then
   echo "ERROR in verbal_description():  XSPEC_UNABSORBED_FLUX variable not set" >> /dev/stderr
   return 1
  else
   UNABSORBED_FLUX_STR=`echo $XSPEC_UNABSORBED_FLUX | awk '{printf "%.2g",$1}'`
   UNABSORBED_FLUX_STR=${UNABSORBED_FLUX_STR/"e"/"x10^"}
  fi
 fi


echo "
################ $OBSID ################
"

if [ "$OBSID" == "stacked_xrt_observation" ] || [ "$OBSID" == "stacked_xrt_observation_wt" ] ;then
 echo -n "Swift observed $OBJNAME for "$EXPOSURE_KS"ks between $FIRSTSTACKXRTDATE
and $LASTSTACKXRTDATE. Swift/XRT "
else
# echo "Swift observed $OBJNAME for "$EXPOSURE_KS"ks on $OBSDATE. Swift/XRT "
 echo "Swift observed $OBJNAME for "$EXPOSURE_KS"ks on $MIDEXP_STRING_DAYFRACTION 
Swift/XRT "
fi
if [ "yes" = "$XRT_ANSWER" ];then
 echo "detected an X-ray source with 
the net count rate of $NETCOUNT_STR cts/s at the position 
of the transient. "
if [ "$NH_LEAVE_FREE" != "yes" ];then
 echo -n "Fixing the absorbing column density 
to the Galactic value in the direction of the source, 
n_H = "$NH_STR"x10^20 cm^-2 (Kalberla et al. 2005 A&A, 440, 775), 
the "
else 
 echo -n "The "
fi
echo -n "spectrum can be fit with the absorbed power law with the photon 
index of $PHOTIND_STR"
if [ "$NH_LEAVE_FREE" = "yes" ];then
 echo -n ", the absorbing column density of 
($XSPEC_NH_STR)x10^20 cm^-2"
fi
echo " and the unabsorbed $GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV keV flux 
of $UNABSORBED_FLUX_STR ergs/cm^2/s. 
"
else
 if autoswift_flag_is_enabled "${AUTOSWIFT_OFFLINE:-}";then
  echo "detected no X-ray source at
the position of the transient with an upper limit
of $NETCOUNT_STR cts/s.

Flux-limit conversion was skipped because offline mode is enabled.

"
 elif web_pimms;then
  WEBPIMMS_UPPER_LIMIT_STR=${WEBPIMMS_UPPER_LIMIT/"E"/"x10^"}
  WEBPIMMS_UPPER_LIMIT_STR=${WEBPIMMS_UPPER_LIMIT_STR/"e"/"x10^"}
  ALTERNATIVE_WEBPIMMS_UPPER_LIMIT_STR=${ALTERNATIVE_WEBPIMMS_UPPER_LIMIT/"E"/"x10^"}
  ALTERNATIVE_WEBPIMMS_UPPER_LIMIT_STR=${ALTERNATIVE_WEBPIMMS_UPPER_LIMIT_STR/"e"/"x10^"}
  APEC_WEBPIMMS_UPPER_LIMIT_STR=${APEC_WEBPIMMS_UPPER_LIMIT/"E"/"x10^"}
  APEC_WEBPIMMS_UPPER_LIMIT_STR=${APEC_WEBPIMMS_UPPER_LIMIT_STR/"e"/"x10^"}
  echo "detected no X-ray source at 
the position of the transient with an upper limit 
of $NETCOUNT_STR cts/s. Assuming power law emission with 
the photon index of 2 and HI column density of "$NH_STR"x10^20 cm^-2
(Kalberla et al. 2005 A&A, 440, 775) this translates to 
the unabsorbed $GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV keV flux limit of $WEBPIMMS_UPPER_LIMIT_STR ergs/cm^2/s. 
Alternatively, assuming the photon index of 1.7 and HI column density of 3x10^20 cm^-2
we obtain the unabsorbed $GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV keV flux limit of $ALTERNATIVE_WEBPIMMS_UPPER_LIMIT_STR ergs/cm^2/s.
Assuming kT= 2 keV thermal plasma emission and HI column density of "$NH_STR"x10^20 cm^-2
(Kalberla et al. 2005 A&A, 440, 775) this translates to 
the unabsorbed $GLOBAL_ENERGY_RANGE_LOW_KEV-$GLOBAL_ENERGY_RANGE_HIGH_KEV keV flux limit of $APEC_WEBPIMMS_UPPER_LIMIT_STR ergs/cm^2/s.

"
 else
  echo "WARNING: WebPIMMS conversion failed; retaining the count-rate upper limit only" >> /dev/stderr
  echo "detected no X-ray source at
the position of the transient with an upper limit
of $NETCOUNT_STR cts/s.

The WebPIMMS flux-limit conversion failed; see the processing log.

"
 fi
fi

# UVOT
if [ -f "$OBSID"_lev2/uvot_results_Vega.txt ];then
 LINES_WITH_DETECTIONS=`cat "$OBSID"_lev2/uvot_results_Vega.txt | grep -e "W2 " -e "M2 " -e "W1 " -e " U " -e " B " -e " V " | grep -v '>' | wc -l`
 if [ $LINES_WITH_DETECTIONS -gt 0 ];then
  echo "
An ultraviolet source is detected at the position of the transient 
with the following UVOT magnitudes (Vega system): "
 else
  echo "
No ultraviolet source was detected by UVOT at the position of 
the transient with the following upper limits (Vega system): "
 fi
 cat "$OBSID"_lev2/uvot_results_Vega.txt
 # Print hte black-body fit results only if there are at least two points to fit
 if [ $LINES_WITH_DETECTIONS -gt 2 ];then
  TAND_ERR=`echo "$T_EXTINCTIONCORRECTED" | awk '{print $3" "$4$5}'`
  ROUNDED_T=`echo "$TAND_ERR" | awk '{printf "%.0f000",$1/1000}'`
  REDDENING_REFERENCE_TEXT="(Schlafly
et al. 2011 ApJ, 737, 103)"
  if [ ! -z "$EBmV" ];then
   REDDENING_REFERENCE_TEXT="(adopted value set in autoswift_target.conf)"
  fi
  echo "
Taking into account the Galactic reddening of E(B-V)=$BmV $REDDENING_REFERENCE_TEXT these magnitudes suggest a black-body
emission with the temperature ~ $ROUNDED_T K.


FYI: with the extinction correction and Poole2008 mag2flux conversion we get
$T_EXTINCTIONCORRECTED
FYI: with the extinction correction and Poole2008 mag2flux conversion but as a function of wavelength we get
$T_WAVELENGTH_EXTINCTIONCORRECTED
FYI: assuming NO extinction and uvotsource fluxes we get
$T_UVOTSOURCEFLUXES_NOEXTINCTION
FYI: for UV-only filters with the extinction correction and Poole2008 mag2flux conversion as a function of wavelength we get
$T_UVONLY_WAVELENGTH_EXTINCTIONCORRECTED
"
if [ ! -z "$REDSHIFT" ];then
 echo "FYI: APPLYING z=$REDSHIFT for UV-only filters with the extinction correction and Poole2008 mag2flux conversion as a function of wavelength we get
$T_UVONLY_REDSHIFTED_WAVELENGTH_EXTINCTIONCORRECTED
"
fi

 fi # if [ $LINES_WITH_DETECTIONS -gt 2 ];then
fi # if [ -f "$OBSID"_lev2/uvot_results_Vega.txt ];then


echo "
################################################
"
 #
 #if [ -f "$OBSID"_lev2/planck.eps ];then
 # gv "$OBSID"_lev2/planck.eps &
 #fi
 if [ -f "$OBSID"_lev2/planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps ];then
  # If $FORCE_UVOT_BACKGROUND_OUTER_RADIUS is set, assume we've already seen the plot
  if [ -z "$FORCE_UVOT_BACKGROUND_OUTER_RADIUS" ] && \
     ! autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" && [ -t 0 ];then
   gv "$OBSID"_lev2/planck_extinction_corrected__"$OBJNAME"_"$OBSDATE"_"$OBSID".eps
  fi
 fi
 #
 
 return 0
}


function run_xspec {
 if [ -z "$RUN_XSPEC_PRELIMINARY" ];then
  echo "ERROR in run_xspec(): RUN_XSPEC_PRELIMINARY is not set!" >> /dev/stderr
  return 1
 fi
 if [ -z "$LAB_NH" ];then
  echo "ERROR in run_xspec():  LAB_NH variable not set  (RUN_XSPEC_PRELIMINARY=$RUN_XSPEC_PRELIMINARY)" >> /dev/stderr
  return 1
 fi
 if [ -z "$XRT_ANSWER" ];then
  echo "ERROR in run_xspec():  XRT_ANSWER variable not set  (RUN_XSPEC_PRELIMINARY=$RUN_XSPEC_PRELIMINARY)" >> /dev/stderr
  return 1
 fi
# TOPDIR=$PWD
 if [ -z "$1" ];then
  echo "ERROR in run_xspec(): OBSID is not specified  (RUN_XSPEC_PRELIMINARY=$RUN_XSPEC_PRELIMINARY)" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 if [ ! -d $OBSID ] && [ ! -L $OBSID ] ;then
  echo "ERROR in run_xspec(): $OBSID is not a directory or symlink  PWD=$PWD !" >> /dev/stderr
  return 1
 fi
 echo " ******* Starting run_xspec() *******
RUN_XSPEC_PRELIMINARY=$RUN_XSPEC_PRELIMINARY
running Xspec for $OBSID" >> /dev/stderr
 if [ "$OBSID" == "stacked_xrt_observation" ];then
  cd stacked_xrt_observation
 elif [ "$OBSID" == "stacked_xrt_observation_wt" ];then
  cd stacked_xrt_observation_wt
 else
  cd "$OBSID"_lev2
 fi
 echo "data grouped_spec.pha
setplot energy
ignore bad
ignore 0.0-0.1
$XSPEC_IGNORE_ENERGY_RANGE
" > xspec__tbabs_pow.input

 if [ "yes" = "$XRT_ANSWER" ];then
  echo "abund aspl
model tbabs*pow
$LAB_NH
2
1.77664E-04" >> xspec__tbabs_pow.input
  if [ "$NH_LEAVE_FREE" != "yes" ];then
   echo "freez 1" >> xspec__tbabs_pow.input
  fi
  echo "set stat $XSPEC_STAT
fit 1000
#
# increase line width for plot frame
setplot command lwidth 3
# increase line width for data and model
setplot command lwidth 3 on 0..20
# increase character size by 30%
setplot command csize 1.3
# remove the date time user label from the plot
setplot command time off
# remove the top label from the plot
setplot command label top 
#
setplot device xspec__tbabs_pow__"$OBSID"_"$OBJNAME".ps/ps
setplot rebin 3 9
plot ldata delchi
flux $GLOBAL_ENERGY_RANGE_LOW_KEV $GLOBAL_ENERGY_RANGE_HIGH_KEV err
newpar 1 0.0
flux $GLOBAL_ENERGY_RANGE_LOW_KEV $GLOBAL_ENERGY_RANGE_HIGH_KEV" >> xspec__tbabs_pow.input
 fi

 echo "quit
y
" >> xspec__tbabs_pow.input
 xspec < xspec__tbabs_pow.input > xspec__tbabs_pow.out
 if [ $? -ne 0 ];then
  echo "ERROR running xspec" >> /dev/stderr
  cd $TOPDIR
  return 1
 else
  ps2eps --force --ignoreBB --preserveorientation xspec__tbabs_pow__"$OBSID"_"$OBJNAME".ps
 fi
 ########################################################################
 # Another XSPEC run over the restricted energy range
 ########################################################################
 if [ -f grouped_spec_limrange.pha ];then
  # grouped_spec_limrange.pha with backscal will be present only in the stacked analysis
  echo "data grouped_spec_limrange.pha
exit
" > xspec__limrange.input
 else
echo "data spec_limrange.pha
exit
" > xspec__limrange.input
 fi
 xspec < xspec__limrange.input > xspec__limrange.output
 ########################################################################
 # Parse the xspec__tbabs_pow output
 #XSPEC_NET_COUNTRATE_AND_ERR=`cat xspec__tbabs_pow.out | grep 'Net count rate' | awk '{print $7" "$9}'`
 XSPEC_NET_COUNTRATE_AND_ERR=`cat xspec__limrange.output | grep 'Net count rate' | awk '{print $7" "$9}'`
 ############# Correct the Net count rate reported by Xspec #############
 if [ ! -s xspec_count_rate_correction_factor.txt ];then
  echo "ERROR: cannot find xspec_count_rate_correction_factor.txt" >> /dev/stderr
  cd $TOPDIR
  return 1
 fi
 #XSPEC_NET_COUNTRATE_CORRECTION_FACTOR=`cat xspec_count_rate_correction_factor.txt`
 if [ ! -s xspec_count_rate_correction_factor__limrange.txt ];then
  echo "ERROR: cannot find xspec_count_rate_correction_factor__limrange.txt" >> /dev/stderr
  cd $TOPDIR
  return 1
 fi
 XSPEC_NET_COUNTRATE_CORRECTION_FACTOR=`cat xspec_count_rate_correction_factor__limrange.txt`
 # https://en.wikipedia.org/wiki/Propagation_of_uncertainty
 XSPEC_NET_COUNTRATE_AND_ERR=`echo "$XSPEC_NET_COUNTRATE_AND_ERR $XSPEC_NET_COUNTRATE_CORRECTION_FACTOR" | awk '{printf "%.3lg %.3lg", $1*$3, $2*$3}'`
 ########################################################################
 export XSPEC_NET_COUNTRATE_AND_ERR
 XSPEC_EXPOSURE_TIME_SEC=`cat xspec__tbabs_pow.out  | grep 'Exposure Time:' | grep -v 'Background Exposure Time:' | awk '{print $3" "$4}'` 
 export XSPEC_EXPOSURE_TIME_SEC
 XSPEC_PHOT_INDEX_ERR=`grep PhoIndex xspec__tbabs_pow.out | tail -n1 | awk '{print $5" "$7}'`
 export XSPEC_PHOT_INDEX_ERR
 XSPEC_UNABSORBED_FLUX=`grep -A3 "flux $GLOBAL_ENERGY_RANGE_LOW_KEV $GLOBAL_ENERGY_RANGE_HIGH_KEV" xspec__tbabs_pow.out | grep ergs/cm | tail -n1 | awk '{print $2}' FS='(' | awk '{print $1}' FS=')'`
 if [ "$NH_LEAVE_FREE" = "yes" ];then
  XSPEC_NH_ERR=`grep 'TBabs      nH' xspec__tbabs_pow.out | tail -n1 | awk '{print $6" "$8}'`
  export XSPEC_NH_ERR
 fi
 ###############################
 if [ $RUN_XSPEC_PRELIMINARY -eq 1 ];then
  echo "Completed the preliminary xspec run" >> /dev/stderr
  return 0
 fi
 ###################################################
 # Additional Xspec runs to compute hardness ratio #
 ###################################################
 #if [ "$XRT_ANSWER" == "yes" ];then
  if [ -s xrtmkarf_03_1keV.output ] && [ -s spec_03_1keV.pha ];then
   echo "data spec_03_1keV.pha
exit
" > xspec__03_1keV.input
   xspec < xspec__03_1keV.input > xspec__03_1keV.output
   XSPEC_NET_COUNTRATE_AND_ERR_03_1keV=`cat xspec__03_1keV.output | grep 'Net count rate' | awk '{print $7" "$9}'`
   XSPEC_NET_COUNTRATE_CORRECTION_FACTOR_03_1keV=`cat xspec_count_rate_correction_factor__03_1keV.txt`
   EXPOSURE_TIME_SEC=`cat xspec__03_1keV.output | grep 'Exposure Time: ' | awk '{print $3}'`
   XSPEC_NET_COUNTRATE_AND_ERR_03_1keV=`echo "$XSPEC_NET_COUNTRATE_AND_ERR_03_1keV $XSPEC_NET_COUNTRATE_CORRECTION_FACTOR_03_1keV $EXPOSURE_TIME_SEC" | awk '{if ($2 > 0.0) printf "%.3lg %.3lg\n", $1*$3, $2*$3; else printf "%.3lg %.3lg\n", 1.1479/$4*$3, 1.1479/$4*$3}'` #| awk '{if ( $2 > 0.0 )printf "%.3lg %.3lg", $1*$3, $2*$3 ;else printf "%.3lg %.3lg", 1.1479/$4*$3, 1.1479/$4*$3}'`
  fi
  if [ -s xrtmkarf_1_10keV.output ] && [ -s spec_1_10keV.pha ];then
   echo "data spec_1_10keV.pha
exit
" > xspec__1_10keV.input
   xspec < xspec__1_10keV.input > xspec__1_10keV.output
   XSPEC_NET_COUNTRATE_AND_ERR_1_10keV=`cat xspec__1_10keV.output | grep 'Net count rate' | awk '{print $7" "$9}'`
   XSPEC_NET_COUNTRATE_CORRECTION_FACTOR_1_10keV=`cat xspec_count_rate_correction_factor__1_10keV.txt`
   EXPOSURE_TIME_SEC=`cat xspec__1_10keV.output | grep 'Exposure Time: ' | awk '{print $3}'`
   # -1*log(1-0.6827) = 1.1479 - one-sigma probability of receiving zero photons
   XSPEC_NET_COUNTRATE_AND_ERR_1_10keV=`echo "$XSPEC_NET_COUNTRATE_AND_ERR_1_10keV $XSPEC_NET_COUNTRATE_CORRECTION_FACTOR_1_10keV $EXPOSURE_TIME_SEC" | awk '{if ($2 > 0.0) printf "%.3lg %.3lg\n", $1*$3, $2*$3; else printf "%.3lg %.3lg\n", 1.1479/$4*$3, 1.1479/$4*$3}'` #| awk '{if ( $2 > 0.0 )printf "%.3lg %.3lg", $1*$3, $2*$3 ;else printf "%.3lg %.3lg", 1.1479/$4*$3, 1.1479/$4*$3}'`
  fi
 #fi
 ###################################################
 # Fit the alternative model
 if [ "yes" = "$XRT_ANSWER" ];then
  echo "data grouped_spec.pha
setplot energy
ignore bad
ignore 0.0-0.1
$XSPEC_IGNORE_ENERGY_RANGE
" > xspec__tbabs_apec.input

  if [ "yes" = "$XRT_ANSWER" ];then
   echo "abund aspl
model tbabs*apec
$LAB_NH
1.0


6.88188E-03" >> xspec__tbabs_apec.input
   if [ "$NH_LEAVE_FREE" != "yes" ];then
    echo "freez 1" >> xspec__tbabs_apec.input
   fi
   echo "set stat $XSPEC_STAT
fit 1000
#
# increase line width for plot frame
setplot command lwidth 3
# increase line width for data and model
setplot command lwidth 3 on 0..20
# increase character size by 30%
setplot command csize 1.3
# remove the date time user label from the plot
setplot command time off
# remove the top label from the plot
setplot command label top 
#
setplot device xspec__tbabs_apec__"$OBSID"_"$OBJNAME".ps/ps
setplot rebin 3 9
plot ldata delchi
flux $GLOBAL_ENERGY_RANGE_LOW_KEV $GLOBAL_ENERGY_RANGE_HIGH_KEV err
newpar 1 0.0
flux $GLOBAL_ENERGY_RANGE_LOW_KEV $GLOBAL_ENERGY_RANGE_HIGH_KEV" >> xspec__tbabs_apec.input
  fi

  echo "quit
y
" >> xspec__tbabs_apec.input
  xspec < xspec__tbabs_apec.input > xspec__tbabs_apec.out
  if [ $? -ne 0 ];then
   echo "ERROR running xspec" >> /dev/stderr
   cd $TOPDIR
   return 1
  else
   ps2eps --force --ignoreBB --preserveorientation xspec__tbabs_apec__"$OBSID"_"$OBJNAME".ps
  fi
  # Parse the xspec__tbabs_apec output

  ###############################
  # Convert the spectrum plots
  for PSFILE in *.ps ;do
   if [ -f "$PSFILE" ];then
    if [ -s "$PSFILE" ];then
     convert "$PSFILE" -density 300 -background white -alpha remove -rotate 90 `basename "$PSFILE" .ps`.png
    fi
   fi
  done
  #
  
 fi
 ###################################################
 cd $TOPDIR
 ### Save the lightcurve information
 if [ "$OBSID" != "stacked_xrt_observation" ] && [ "$OBSID" != "stacked_xrt_observation_wt" ] ;then
  if [ "$XRT_ANSWER" == "yes" ];then
   echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate.dat
   # force upper limits for single-photon detections
   echo "DEBUUUGGGGGG   $XSPEC_NET_COUNTRATE_AND_ERR_03_1keV"
   TEST=$(echo "$XSPEC_NET_COUNTRATE_AND_ERR_03_1keV" | awk '{if ( $1 == $2 )print 1 ; else print 2}' )
   if [ $TEST -eq 1 ];then
    echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR_03_1keV  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate_upperlimits__03_1keV.dat
   else
    echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR_03_1keV  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate__03_1keV.dat
   fi
   TEST=$(echo "$XSPEC_NET_COUNTRATE_AND_ERR_1_10keV" | awk '{if ( $1 == $2 )print 1 ; else print 2}' )
   if [ $TEST -eq 1 ];then
    echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR_1_10keV  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate_upperlimits__1_10keV.dat
   else
    echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR_1_10keV  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate__1_10keV.dat
   fi
   # Estimate hardness ratio
   HR_AND_ERR=`echo $XSPEC_NET_COUNTRATE_AND_ERR_03_1keV $XSPEC_NET_COUNTRATE_AND_ERR_1_10keV | awk '{printf "%.3lg %.3lg", $3/$1, $3/$1*sqrt( ($2/$1)*($2/$1) + ($4/$3)*($4/$3) )}'`
   echo "$MIDEXP_JD  $HR_AND_ERR  $OBSID" >> $TOPDIR/autoswift__xrt_hr.dat
   #
   if [ ! -z "$XSPEC_PHOT_INDEX_ERR" ];then
    #echo "$MIDEXP_JD  $XSPEC_PHOT_INDEX_ERR  $OBSID" >> $TOPDIR/autoswift__xrt_photonindex.dat
    echo "$MIDEXP_JD  $XSPEC_PHOT_INDEX_ERR  $XSPEC_UNABSORBED_FLUX  $OBSID" >> $TOPDIR/autoswift__xrt_photonindex.dat
    #
    if [ "$NH_LEAVE_FREE" = "yes" ];then
     echo "$XSPEC_NH_ERR" >> $TOPDIR/autoswift__xrt_nHI.dat
    fi
    #
   fi
  else
   echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate_upperlimits.dat
   #
   echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR_03_1keV  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate_upperlimits__03_1keV.dat
   echo "$MIDEXP_JD  $XSPEC_NET_COUNTRATE_AND_ERR_1_10keV  $OBSID" >> $TOPDIR/autoswift__xrt_netcountrate_upperlimits__1_10keV.dat
   #
  fi # if [ "$XRT_ANSWER" == "yes" ];then
 fi # if [ "$OBSID" != "stacked_xrt_observation" ];then
 ###
 return 0
}

function get_NH_from_LAB {
 if [ ! -z "$LAB_NH" ];then
  echo "LAB_NH is already set to $LAB_NH" >> /dev/stderr
  echo $LAB_NH
  export LAB_NH
  return 0
 fi
 if [ -s n_He22_from_LAB.txt ];then
  LAB_NH=`cat n_He22_from_LAB.txt`
  echo "LAB_NH is set in n_He22_from_LAB.txt to $LAB_NH" >> /dev/stderr
  echo $LAB_NH
  export LAB_NH
  return 0
 fi
 if autoswift_flag_is_enabled "${AUTOSWIFT_OFFLINE:-}";then
  echo "ERROR: LAB_NH must be set in autoswift_target.conf when --offline is used" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_RA" ];then
  echo "ERROR: OBJ_RA is not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_DEC" ];then
  echo "ERROR: OBJ_DEC is not set" >> /dev/stderr
  return 1
 fi
 command -v skycoor &>/dev/null
 if [ $? -ne 0 ];then
  echo "ERROR: please install skycoor from WCSTools" >> /dev/stderr
  return 1
 fi
 local STR
 STR=`skycoor -j "$OBJ_RA" "$OBJ_DEC" J2000`
 RA_HMS=`echo $STR | awk '{print $1}'`
 RA_HMS=${RA_HMS//":"/"+"}
 DEC_HMS=`echo $STR | awk '{print $2}'`
 DEC_HMS=${DEC_HMS//":"/"+"}

 LAB_NH=`curl --silent 'https://www.astro.uni-bonn.de/hisurvey/AllSky_profiles/index.php' --data "coordinates=radec&ral=$RA_HMS&decb=$DEC_HMS&beam=0.2&lab=lab&search=Search" | grep -A1 Interpolated | tail -n1 | awk '{print $2}' FS='>' | awk '{printf "%.4lf",$1/1e22}'`
 if [ $? -ne 0 ];then
  echo "ERROR in get_NH_from_LAB(): an error occured while running curl" >> /dev/stderr
  return 1
 fi
 
 if [ -z "$LAB_NH" ];then
  echo "ERROR in get_NH_from_LAB(): LAB_NH is not set after the curl run" >> /dev/stderr
  return 1
 fi
 
 echo "Saving $LAB_NH to n_He22_from_LAB.txt" >> /dev/stderr
 echo $LAB_NH > n_He22_from_LAB.txt
 
 echo $LAB_NH
 
 export LAB_NH

 return 0
}

##### Per-directory target configuration #####
# The canonical target name, coordinates and analysis parameters are stored in
# $TOPDIR/autoswift_target.conf so the script itself never needs to be edited
# for a new target. Swift FITS headers set RA_OBJ/DEC_OBJ to the achieved
# pointing position (not the true source position) and the OBJECT name may
# change from one observation to another within the same campaign (TOO, alias
# names, typos), so once the config file exists the header values are ignored.

function get_header_object_for_obsid {
 # Sets HDR_OBJNAME HDR_RA_OBJ HDR_DEC_OBJ from the FITS headers of the first
 # readable UVOT sky image or XRT event file of the given OBSID.
 # These are the OBSERVATORY-SUPPLIED values: the name may be an alias and the
 # coordinates are the pointing position - do not use them for science directly!
 if [ -z "$1" ];then
  echo "ERROR in get_header_object_for_obsid(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 HDR_OBJNAME=""
 HDR_RA_OBJ=""
 HDR_DEC_OBJ=""
 if [ ! -d $OBSID/uvot/image ] && [ ! -d $OBSID/xrt/event ] ;then
  echo "ERROR in get_header_object_for_obsid(): cannot find UVOT image directory $OBSID/uvot/image or XRT event directory $OBSID/xrt/event" >> /dev/stderr
  return 1
 fi
 for UVOTIMAGE in $OBSID/uvot/image/sw0*u??_sk.img* $OBSID/xrt/event/sw0*po_cl.evt* ;do
  if [ ! -f $UVOTIMAGE ];then
   echo "WARNING from get_header_object_for_obsid(): cannot find FITS file $UVOTIMAGE" >> /dev/stderr
   continue
  fi
  HDR_OBJNAME=`listhead $UVOTIMAGE | grep OBJECT | head -n1 | awk '{print $2}' FS="'" | awk '{print $1}'`
  if [ -z "$HDR_OBJNAME" ];then
   echo "WARNING from get_header_object_for_obsid(): OBJECT is not set in $UVOTIMAGE" >> /dev/stderr
   # maybe this is just a bad file?
   continue
  fi
  HDR_RA_OBJ=`listhead $UVOTIMAGE | grep RA_OBJ | head -n1 | awk '{print $3}'`
  if [ -z "$HDR_RA_OBJ" ];then
   echo "WARNING from get_header_object_for_obsid(): RA_OBJ is not set in $UVOTIMAGE" >> /dev/stderr
   continue
  fi
  HDR_DEC_OBJ=`listhead $UVOTIMAGE | grep DEC_OBJ | head -n1 | awk '{print $3}'`
  if [ -z "$HDR_DEC_OBJ" ];then
   echo "WARNING from get_header_object_for_obsid(): DEC_OBJ is not set in $UVOTIMAGE" >> /dev/stderr
   continue
  fi
  break
 done
 if [ -z "$HDR_OBJNAME" ] || [ -z "$HDR_RA_OBJ" ] || [ -z "$HDR_DEC_OBJ" ];then
  echo "ERROR in get_header_object_for_obsid(): could not read OBJECT/RA_OBJ/DEC_OBJ from the FITS headers in $OBSID" >> /dev/stderr
  return 1
 fi
 export HDR_OBJNAME HDR_RA_OBJ HDR_DEC_OBJ
 return 0
}

function convert_input_coordinates_to_decimal_deg {
 # Converts OBJ_RA OBJ_DEC from HH:MM:SS.ss +DD:MM:SS.s to decimal degrees
 # (if needed) and validates the result.
 if [ -z "$OBJ_RA" ] || [ -z "$OBJ_DEC" ];then
  echo "ERROR in convert_input_coordinates_to_decimal_deg(): OBJ_RA or OBJ_DEC is not set" >> /dev/stderr
  return 1
 fi
 case "$OBJ_RA$OBJ_DEC" in
  *:*)
   command -v skycoor &>/dev/null
   if [ $? -ne 0 ];then
    echo "ERROR: please install skycoor from WCSTools (needed to convert sexagesimal coordinates)" >> /dev/stderr
    return 1
   fi
   local STR
   STR=`skycoor -d -n 7 "$OBJ_RA" "$OBJ_DEC" J2000`
   OBJ_RA=`echo "$STR" | awk '{print $1}'`
   OBJ_DEC=`echo "$STR" | awk '{print $2}'`
   ;;
 esac
 local TEST
 TEST=`echo "$OBJ_RA $OBJ_DEC" | awk '{if ( $1+0==$1 && $2+0==$2 && $1>=0.0 && $1<360.0 && $2>=-90.0 && $2<=90.0 ) print 1 ;else print 0}'`
 if [ "$TEST" != "1" ];then
  echo "ERROR: the coordinates '$OBJ_RA $OBJ_DEC' do not look like valid decimal degrees (0<=RA<360, -90<=Dec<=90)" >> /dev/stderr
  return 1
 fi
 export OBJ_RA OBJ_DEC
 return 0
}

function sanitize_objname {
 # OBJNAME ends up in file names and the config file is sourced by bash,
 # so remove shell-special and path-breaking characters from it.
 local ORIGINAL_OBJNAME="$OBJNAME"
 OBJNAME=`echo "$OBJNAME" | tr -s ' \t/' '_' | tr -d ';$"'\''\`'`
 if [ "$OBJNAME" != "$ORIGINAL_OBJNAME" ];then
  echo "WARNING: the target name '$ORIGINAL_OBJNAME' was sanitized to '$OBJNAME'" >> /dev/stderr
 fi
 export OBJNAME
 return 0
}

function check_pointing_offset_from_target {
 # Warn if the spacecraft pointing recorded in the FITS header is suspiciously
 # far from the configured target position - this catches observations of a
 # different target accidentally placed in this directory.
 if [ -z "$HDR_RA_OBJ" ] || [ -z "$HDR_DEC_OBJ" ];then
  return 0
 fi
 : ${MAX_POINTING_OFFSET_ARCMIN="10"}
 local POINTING_OFFSET_ARCMIN
 POINTING_OFFSET_ARCMIN=`echo "$OBJ_RA $OBJ_DEC $HDR_RA_OBJ $HDR_DEC_OBJ" | awk '{pi=3.14159265358979; dra=$3-$1; if( dra>180.0 )dra=dra-360.0; if( dra<-180.0 )dra=dra+360.0; dra=dra*cos($2*pi/180.0); ddec=$4-$2; printf "%.1f", sqrt(dra*dra+ddec*ddec)*60.0}'`
 local TEST
 TEST=`echo "$POINTING_OFFSET_ARCMIN $MAX_POINTING_OFFSET_ARCMIN" | awk '{if ( $1 > $2 ) print 1 ;else print 0}'`
 if [ "$TEST" = "1" ];then
  echo "WARNING!!!! The pointing position $HDR_RA_OBJ $HDR_DEC_OBJ is $POINTING_OFFSET_ARCMIN arcmin away from the target $OBJNAME $OBJ_RA $OBJ_DEC (warning limit MAX_POINTING_OFFSET_ARCMIN=$MAX_POINTING_OFFSET_ARCMIN) - is this observation really pointed at the target?!" >> /dev/stderr
 else
  echo "Pointing offset from the target: $POINTING_OFFSET_ARCMIN arcmin"
 fi
 return 0
}

function load_target_config {
 # Source $TOPDIR/autoswift_target.conf if it exists.
 # Returns 1 if there is no config file (the caller should then create one);
 # exits on a broken config file - we must never silently fall back to the
 # header pointing coordinates.
 if [ ! -s "$TOPDIR/autoswift_target.conf" ];then
  return 1
 fi
 . "$TOPDIR/autoswift_target.conf"
 if [ -z "$OBJNAME" ] || [ -z "$OBJ_RA" ] || [ -z "$OBJ_DEC" ];then
  echo "ERROR: $TOPDIR/autoswift_target.conf must set OBJNAME, OBJ_RA and OBJ_DEC
Please fix or remove the config file and restart the script." >> /dev/stderr
  exit 1
 fi
 convert_input_coordinates_to_decimal_deg
 if [ $? -ne 0 ];then
  echo "ERROR parsing the target coordinates from $TOPDIR/autoswift_target.conf" >> /dev/stderr
  exit 1
 fi
 sanitize_objname
 if [ ! -z "$EBmV" ];then
  local TEST_EBMV
  TEST_EBMV=`echo "$EBmV" | awk '{if ( $1+0==$1 && $1>=0.0 ) print 1 ;else print 0}'`
  if [ "$TEST_EBMV" != "1" ];then
   echo "ERROR: EBmV='$EBmV' in $TOPDIR/autoswift_target.conf does not look like a valid E(B-V) value" >> /dev/stderr
   exit 1
  fi
 fi
 # Default UVOT background annulus radii (arcsec).
 # Deliberately no ':' in the parameter expansions below: setting an explicitly
 # EMPTY FORCE_UVOT_BACKGROUND_OUTER_RADIUS in the config file re-enables the
 # interactive ds9 inspection of the UVOT background region.
 : ${FORCE_UVOT_BACKGROUND_INNER_RADIUS="7"}
 : ${FORCE_UVOT_BACKGROUND_OUTER_RADIUS="20"}
 export TARGET_CONFIG_LOADED=1
 export OBJNAME OBJ_RA OBJ_DEC
 export JD0 LAB_NH EBmV REDSHIFT NH_LEAVE_FREE XSPEC_STAT FILTER_GRADE XSPEC_IGNORE_ENERGY_RANGE
 export XRT_DATAMODE XRT_PC_FILTER_GRADE XRT_WT_FILTER_GRADE
 export GRPPHA_FLAG_BAD_CHANNELS GROUP_MIN GROUP_MIN_STACKED_SPECTRUM UVOT_APERTURE
 export FORCE_UVOT_BACKGROUND_INNER_RADIUS FORCE_UVOT_BACKGROUND_OUTER_RADIUS
 export FORCE_XRT_ANSWER FORCE_XRT_ANSWER_STACKED XRTPIPELINE_OBSMODE XRTPIPELINE_DATAMODE
 export MIN_XRT_EXPOSURE_TIME_SEC MAX_POINTING_OFFSET_ARCMIN
 export XRT_STACKED_SRC_RADIUS_PIX XRT_STACKED_BKG_INNER_PIX XRT_STACKED_BKG_OUTER_PIX
 export XRT_STACKED_WT_BKG_INNER_PIX XRT_STACKED_WT_BKG_OUTER_PIX
 echo "Loaded the target configuration from $TOPDIR/autoswift_target.conf
$OBJNAME $OBJ_RA $OBJ_DEC -- the target from autoswift_target.conf"
 return 0
}

function ask_user_for_jd0 {
 # JD0 is used for PLOTTING PURPOSES ONLY: it is the zero point of the
 # time axis of the light-curve plots (labeled JD-JD0), e.g. the discovery time.
 # If the user skips the question, JD0 stays unset and will be set
 # automatically to the JD of the first observation (the pre-existing behavior).
 if [ ! -z "$JD0" ];then
  return 0
 fi
 # Never ask in non-interactive runs
 if [ ! -t 0 ] || autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ "$AUTOSWIFT_ASSUME_YES" = "yes" ];then
  return 0
 fi
 local JD0_ANSWER TEST_JD0
 while true ;do
  echo "### JD0 is not set in autoswift_target.conf
### JD0 is used for plotting purposes only: the light-curve time axis will show JD-JD0
### (a good choice is the discovery time, e.g. 2459291.9236).
### Enter JD0, or press ENTER to skip - then JD0 will be set automatically
### to the JD of the first observation:"
  read JD0_ANSWER
  if [ -z "$JD0_ANSWER" ];then
   echo "JD0 will be set automatically to the JD of the first observation"
   return 0
  fi
  TEST_JD0=`echo "$JD0_ANSWER" | awk '{if ( $1+0==$1 && $1>2400000.0 && $1<2500000.0 ) print 1 ;else print 0}'`
  if [ "$TEST_JD0" = "1" ];then
   JD0="$JD0_ANSWER"
   export JD0
   # Remember the answer for future runs in this directory
   grep --quiet '^#JD0=' "$TOPDIR/autoswift_target.conf"
   if [ $? -eq 0 ];then
    sed -i "s|^#JD0=.*|JD0=\"$JD0\"|" "$TOPDIR/autoswift_target.conf"
   else
    echo "JD0=\"$JD0\"" >> "$TOPDIR/autoswift_target.conf"
   fi
   echo "JD0=$JD0 saved to $TOPDIR/autoswift_target.conf"
   return 0
  fi
  echo "'$JD0_ANSWER' does not look like a valid JD (expecting a number like 2459291.9236) - please try again!"
 done
}

function scan_observation_headers {
 # Collect OBJECT/RA_OBJ/DEC_OBJ from ALL observation directories
 # (the OBJECT name may differ between observations of the same target!).
 HEADER_SCAN_RESULTS=""
 local OBSID
 for OBSID in 0* ;do
  # same skip filters as the main observation loop
  echo $OBSID | grep --quiet '_lev'
  if [ $? -eq 0 ];then
   continue
  fi
  if [ ! -d $OBSID ] && [ ! -L $OBSID ];then
   continue
  fi
  get_header_object_for_obsid "$OBSID"
  if [ $? -ne 0 ];then
   continue
  fi
  HEADER_SCAN_RESULTS="$HEADER_SCAN_RESULTS
$OBSID  $HDR_OBJNAME  $HDR_RA_OBJ  $HDR_DEC_OBJ"
 done
 if [ -z "$HEADER_SCAN_RESULTS" ];then
  echo "ERROR in scan_observation_headers(): no readable observation directories found in $TOPDIR" >> /dev/stderr
  return 1
 fi
 echo "Observation header scan (OBSID  OBJECT  RA_PNT  DEC_PNT):$HEADER_SCAN_RESULTS"
 echo "Distinct OBJECT names found in the FITS headers:"
 echo "$HEADER_SCAN_RESULTS" | grep -v '^$' | awk '{print $2}' | sort | uniq -c | sort -rn
 return 0
}

function propose_and_write_target_config {
 # Propose a canonical target name and position from the observation headers,
 # let the user confirm or correct them, and write the target configuration.
 #
 # Baseline proposal: the most common OBJECT name and the mean pointing position
 local PROPOSED_OBJNAME PROPOSED_RA PROPOSED_DEC PROPOSED_SOURCE
 PROPOSED_OBJNAME=`echo "$HEADER_SCAN_RESULTS" | grep -v '^$' | awk '{print $2}' | sort | uniq -c | sort -rn | head -n1 | awk '{print $2}'`
 PROPOSED_RA=`echo "$HEADER_SCAN_RESULTS" | grep -v '^$' | awk '{sum+=$3;n++} END {if( n>0 ) printf "%.7f",sum/n}'`
 PROPOSED_DEC=`echo "$HEADER_SCAN_RESULTS" | grep -v '^$' | awk '{sum+=$4;n++} END {if( n>0 ) printf "%.7f",sum/n}'`
 PROPOSED_SOURCE="mean POINTING position from the FITS headers - VERIFY THE TARGET POSITION MANUALLY!"
 # Extra parameters that may be pre-filled from the legacy database
 local LEGACY_JD0="" LEGACY_LAB_NH="" LEGACY_REDSHIFT="" LEGACY_NH_LEAVE_FREE="" LEGACY_XSPEC_STAT=""
 local LEGACY_FILTER_GRADE="" LEGACY_XSPEC_IGNORE_ENERGY_RANGE="" LEGACY_GRPPHA_FLAG_BAD_CHANNELS=""
 local LEGACY_GROUP_MIN="" LEGACY_GROUP_MIN_STACKED_SPECTRUM="" LEGACY_UVOT_APERTURE=""
 local LEGACY_UVOT_BKG_INNER="" LEGACY_UVOT_BKG_OUTER="" LEGACY_FORCE_XRT_ANSWER=""
 # Optional values remain empty in a newly generated public configuration.
 ### Let the user confirm or correct the proposal
 local CONFIRM_ANSWER USERINPUT_NAME USERINPUT_RA USERINPUT_DEC
 while true ;do
  echo "
##### Proposed target configuration #####
Object name : $PROPOSED_OBJNAME
RA  (J2000) : $PROPOSED_RA
Dec (J2000) : $PROPOSED_DEC
Source of the proposed values: $PROPOSED_SOURCE
The configuration will be saved to $TOPDIR/autoswift_target.conf"
  if [ "$AUTOSWIFT_ASSUME_YES" = "yes" ];then
   echo "AUTOSWIFT_ASSUME_YES=yes - accepting the proposed target configuration without asking"
   break
  fi
  echo "### Accept this target name and position? (yes/no)"
  read CONFIRM_ANSWER
  if [ "yes" = "$CONFIRM_ANSWER" ] || [ "y" = "$CONFIRM_ANSWER" ] || [ "ys" = "$CONFIRM_ANSWER" ] || [ "Yes" = "$CONFIRM_ANSWER" ] || [ "YES" = "$CONFIRM_ANSWER" ] ;then
   break
  elif [ "no" = "$CONFIRM_ANSWER" ] || [ "n" = "$CONFIRM_ANSWER" ] || [ "N" = "$CONFIRM_ANSWER" ] || [ "NO" = "$CONFIRM_ANSWER" ] ;then
   echo "### Enter the target name (no spaces; ENTER to keep '$PROPOSED_OBJNAME'):"
   read USERINPUT_NAME
   if [ ! -z "$USERINPUT_NAME" ];then
    PROPOSED_OBJNAME="$USERINPUT_NAME"
   fi
   echo "### Enter the target RA Dec (J2000) separated by a space, decimal degrees or HH:MM:SS.ss +DD:MM:SS.s (ENTER to keep '$PROPOSED_RA $PROPOSED_DEC'):"
   read USERINPUT_RA USERINPUT_DEC
   if [ ! -z "$USERINPUT_RA" ] && [ ! -z "$USERINPUT_DEC" ];then
    OBJ_RA="$USERINPUT_RA"
    OBJ_DEC="$USERINPUT_DEC"
    convert_input_coordinates_to_decimal_deg
    if [ $? -ne 0 ];then
     echo "Please try again!"
     continue
    fi
    PROPOSED_RA="$OBJ_RA"
    PROPOSED_DEC="$OBJ_DEC"
   fi
   # show the updated proposal for confirmation
   continue
  fi
 done
 OBJNAME="$PROPOSED_OBJNAME"
 sanitize_objname
 PROPOSED_OBJNAME="$OBJNAME"
 #
 ### Warn about state files recorded in previous runs with possibly different coordinates
 if [ -s "$TOPDIR/autoswift_obsid_xrt_answers.txt" ];then
  echo "WARNING: $TOPDIR/autoswift_obsid_xrt_answers.txt already exists!
The recorded source-visibility answers may have been given for a different target position.
Delete that file and re-run if the target position used before was wrong!" >> /dev/stderr
 fi
 if [ -s "$TOPDIR/n_He22_from_LAB.txt" ];then
  echo "WARNING: $TOPDIR/n_He22_from_LAB.txt already exists!
The cached n_H value may have been queried for a different target position.
Delete that file and re-run if the target position used before was wrong!" >> /dev/stderr
 fi
 #
 ### Write the config file
 local CONFFILE="$TOPDIR/autoswift_target.conf"
 # The scan table lines must carry a leading # - this file is sourced by bash
 local COMMENTED_HEADER_SCAN_RESULTS
 COMMENTED_HEADER_SCAN_RESULTS=`echo "$HEADER_SCAN_RESULTS" | grep -v '^$' | sed 's/^/#  /'`
 echo "# autoswift per-directory target configuration
# This file is sourced by autoswift.sh (bash syntax, KEY=\"value\").
# It was generated by autoswift.sh - edit it freely; it will not be overwritten.
# Once this file exists the OBJECT/RA_OBJ/DEC_OBJ FITS header values are
# ignored: Swift headers record the POINTING position, not the source position.
#
# Observation header scan at the time this file was created
# (OBSID  OBJECT  RA_PNT  DEC_PNT):
$COMMENTED_HEADER_SCAN_RESULTS
#
# Name/coordinates proposed from: $PROPOSED_SOURCE
#
##### Mandatory: canonical target name and position #####
OBJNAME=\"$PROPOSED_OBJNAME\"
# J2000, decimal degrees or HH:MM:SS.ss +DD:MM:SS.s
OBJ_RA=\"$PROPOSED_RA\"
OBJ_DEC=\"$PROPOSED_DEC\"
" > "$CONFFILE"
 #
 # The optional keys below are pre-filled (uncommented) only when the legacy
 # database supplied a value; otherwise they are written commented-out with
 # the default value for easy hand-editing.
 if [ ! -z "$LEGACY_JD0" ];then echo "# Reference epoch (JD) for the light-curve plots, e.g. the discovery time
JD0=\"$LEGACY_JD0\"" >> "$CONFFILE" ;else echo "# Reference epoch (JD) for the light-curve plots, e.g. the discovery time
# (default: the JD of the first observation)
#JD0=\"\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_LAB_NH" ];then echo "# Galactic n_H in units of 1e22 cm^-2
LAB_NH=\"$LEGACY_LAB_NH\"" >> "$CONFFILE" ;else echo "# Galactic n_H in units of 1e22 cm^-2 (default: queried from the LAB survey for OBJ_RA OBJ_DEC)
#LAB_NH=\"\"" >> "$CONFFILE" ;fi
 echo "# Reddening E(B-V) used for the UVOT extinction correction
# (default: the FULL line-of-sight Galactic value queried from NED,
#  which often overestimates the actual reddening of a Galactic source)
#EBmV=\"\"" >> "$CONFFILE"
 if [ ! -z "$LEGACY_REDSHIFT" ];then echo "# Source redshift (for extragalactic targets)
REDSHIFT=\"$LEGACY_REDSHIFT\"" >> "$CONFFILE" ;else echo "# Source redshift (for extragalactic targets)
#REDSHIFT=\"\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_NH_LEAVE_FREE" ];then echo "# Leave n_H free in the spectral fits? (yes/no)
NH_LEAVE_FREE=\"$LEGACY_NH_LEAVE_FREE\"" >> "$CONFFILE" ;else echo "# Leave n_H free in the spectral fits? (yes/no)
#NH_LEAVE_FREE=\"no\"" >> "$CONFFILE" ;fi
 echo "
##### X-ray spectral analysis #####" >> "$CONFFILE"
 if [ ! -z "$LEGACY_XSPEC_STAT" ];then echo "XSPEC_STAT=\"$LEGACY_XSPEC_STAT\"" >> "$CONFFILE" ;else echo "#XSPEC_STAT=\"cstat\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_FILTER_GRADE" ];then echo "# Override the mode-specific XRT grade defaults; use 0 to test for optical loading
FILTER_GRADE=\"$LEGACY_FILTER_GRADE\"" >> "$CONFFILE" ;else echo "# XRT event grade filter; grade 0 is an optical-loading diagnostic
# Defaults: PC 0-12, WT 0-2. When set, FILTER_GRADE overrides both modes.
#FILTER_GRADE=\"0\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_XSPEC_IGNORE_ENERGY_RANGE" ];then echo "XSPEC_IGNORE_ENERGY_RANGE=\"$LEGACY_XSPEC_IGNORE_ENERGY_RANGE\"" >> "$CONFFILE" ;else echo "# The count-rate PHA channel range is derived from this automatically
#XSPEC_IGNORE_ENERGY_RANGE=\"ignore **-0.3 10.0-**\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_GRPPHA_FLAG_BAD_CHANNELS" ];then echo "GRPPHA_FLAG_BAD_CHANNELS=\"$LEGACY_GRPPHA_FLAG_BAD_CHANNELS\"" >> "$CONFFILE" ;else echo "#GRPPHA_FLAG_BAD_CHANNELS=\"bad 0-29\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_GROUP_MIN" ];then echo "GROUP_MIN=\"$LEGACY_GROUP_MIN\"" >> "$CONFFILE" ;else echo "# Spectral binning for individual observations (default: 9 for chi, 1 for cstat)
#GROUP_MIN=\"\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_GROUP_MIN_STACKED_SPECTRUM" ];then echo "GROUP_MIN_STACKED_SPECTRUM=\"$LEGACY_GROUP_MIN_STACKED_SPECTRUM\"" >> "$CONFFILE" ;else echo "#GROUP_MIN_STACKED_SPECTRUM=\"25\"" >> "$CONFFILE" ;fi
 echo "
##### XRT pipeline / detection #####
#XRTPIPELINE_OBSMODE=\"obsmode=POINTING\"
#XRTPIPELINE_DATAMODE=\"\"
# Select the longer usable PC/WT exposure (auto), or force one mode (pc/wt)
#XRT_DATAMODE=\"auto\"
# Drop XRT exposures shorter than this (WT data in AUTO mode mostly)
#MIN_XRT_EXPOSURE_TIME_SEC=\"100\"" >> "$CONFFILE"
 if [ ! -z "$LEGACY_FORCE_XRT_ANSWER" ];then echo "# Skip the per-observation 'Is the source visible?' ds9 check (yes/no)
FORCE_XRT_ANSWER=\"$LEGACY_FORCE_XRT_ANSWER\"" >> "$CONFFILE" ;else echo "# Skip the per-observation 'Is the source visible?' ds9 check (yes/no);
# when unset, answers recorded in autoswift_obsid_xrt_answers.txt are reused
#FORCE_XRT_ANSWER=\"\"" >> "$CONFFILE" ;fi
 echo "# Same for the stacked PC/WT images (these otherwise always ask)
#FORCE_XRT_ANSWER_STACKED=\"\"" >> "$CONFFILE"
 echo "
##### UVOT photometry #####" >> "$CONFFILE"
 if [ ! -z "$LEGACY_UVOT_APERTURE" ];then echo "# UVOT aperture radius (arcsec)
UVOT_APERTURE=\"$LEGACY_UVOT_APERTURE\"" >> "$CONFFILE" ;else echo "# UVOT aperture radius (arcsec)
#UVOT_APERTURE=\"5\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_UVOT_BKG_INNER" ];then echo "FORCE_UVOT_BACKGROUND_INNER_RADIUS=\"$LEGACY_UVOT_BKG_INNER\"" >> "$CONFFILE" ;else echo "# UVOT background annulus radii (arcsec)
#FORCE_UVOT_BACKGROUND_INNER_RADIUS=\"7\"" >> "$CONFFILE" ;fi
 if [ ! -z "$LEGACY_UVOT_BKG_OUTER" ];then echo "FORCE_UVOT_BACKGROUND_OUTER_RADIUS=\"$LEGACY_UVOT_BKG_OUTER\"" >> "$CONFFILE" ;else echo "# Set the OUTER radius to an explicitly empty value to enable the interactive
# ds9 inspection of the UVOT background region
#FORCE_UVOT_BACKGROUND_OUTER_RADIUS=\"20\"" >> "$CONFFILE" ;fi
 echo "
##### Stacked-image extraction regions (XRT pixels) #####
#XRT_STACKED_SRC_RADIUS_PIX=\"20\"
#XRT_STACKED_BKG_INNER_PIX=\"30\"
#XRT_STACKED_BKG_OUTER_PIX=\"80\"
# WT background annulus symmetric about 100 pix, see https://www.swift.ac.uk/analysis/xrt/backscal.php
#XRT_STACKED_WT_BKG_INNER_PIX=\"70\"
#XRT_STACKED_WT_BKG_OUTER_PIX=\"130\"

##### Sanity checks #####
# Warn if an observation pointing is further than this from the target (arcmin)
#MAX_POINTING_OFFSET_ARCMIN=\"10\"" >> "$CONFFILE"
 #
 echo "The target configuration was saved to $CONFFILE
Edit that file to change the analysis parameters for future re-runs in this directory."
 return 0
}

function get_object_name_ra_dec_from_uvot_or_xrt {
 if [ -z "$1" ];then
  echo "ERROR in get_object_name_ra_dec_from_uvot_or_xrt(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 if [ ! -d $OBSID ] && [ ! -L $OBSID ];then
  echo "ERROR in get_object_name_ra_dec_from_uvot_or_xrt(): $OBSID is not a directory or symlink  PWD=$PWD !" >> /dev/stderr
  return 1
 fi
 command -v listhead &>/dev/null
 if [ $? -ne 0 ];then
  echo "ERROR in get_object_name_ra_dec_from_uvot_or_xrt(): please install  listhead  from CFITSIO" >> /dev/stderr
  return 1
 fi 
 if [ ! -d $OBSID/uvot/image ] && [ ! -d $OBSID/xrt/event ] ;then
  echo "ERROR in get_object_name_ra_dec_from_uvot_or_xrt(): cannot find UVOT image directory $OBSID/uvot/image or XRT event directory $OBSID/xrt/event" >> /dev/stderr
  return 1
 fi
 get_header_object_for_obsid "$OBSID"
 if [ $? -ne 0 ];then
  return 1
 fi
 echo "$HDR_OBJNAME $HDR_RA_OBJ $HDR_DEC_OBJ -- from the FITS header"
 #
 if [ "$TARGET_CONFIG_LOADED" = "1" ];then
  # The per-directory autoswift_target.conf overrides the header values:
  # Swift headers record the achieved POINTING position in RA_OBJ/DEC_OBJ and
  # the OBJECT name may change between observations of the same target.
  echo "$HDR_OBJNAME $HDR_RA_OBJ $HDR_DEC_OBJ -- IGNORED, using the target from autoswift_target.conf"
  check_pointing_offset_from_target
 else
  echo "ERROR: target configuration is not loaded; refusing to use pointing coordinates as source coordinates" >> /dev/stderr
  return 1
 fi

 echo "$OBJNAME $OBJ_RA $OBJ_DEC -- final"
 
 # Final check
 if [ -z "$OBJ_RA" ];then
  echo "ERROR in get_object_name_ra_dec_from_uvot_or_xrt()  OBJ_RA is not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$OBJ_DEC" ];then
  echo "ERROR in get_object_name_ra_dec_from_uvot_or_xrt()  OBJ_DEC is not set" >> /dev/stderr
  return 1
 fi
 
 return 0
}

function get_xrt_cleaned_event_exposure_seconds {
 if [ -z "$1" ] || [ ! -s "$1" ];then
  return 1
 fi
 local EXPOSURE_SECONDS
 EXPOSURE_SECONDS=`listhead "$1" 2>/dev/null | awk '$1 == "EXPOSURE=" {print $2; exit}'`
 if ! autoswift_xrt_exposure_is_usable "$EXPOSURE_SECONDS" 0;then
  return 1
 fi
 printf '%s\n' "$EXPOSURE_SECONDS"
}

function select_xrt_mode_for_observation {
 if [ -z "$1" ];then
  echo "ERROR in select_xrt_mode_for_observation(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID="$1"
 local REQUESTED_MODE="${2:-AUTO}"
 local LEVEL2DIR="$TOPDIR/${OBSID}_lev2"
 local PC_STEM="xpcw3po" WT_STEM="xwtw2po"
 local PC_EVENT="sw${OBSID}${PC_STEM}_cl.evt" WT_EVENT="sw${OBSID}${WT_STEM}_cl.evt"
 local PC_REGION="sw${OBSID}${PC_STEM}.reg" WT_REGION="sw${OBSID}${WT_STEM}.reg"
 local PC_EXPMAP="sw${OBSID}${PC_STEM}_ex.img" WT_EXPMAP="sw${OBSID}${WT_STEM}_ex.img"
 local PC_EXPOSURE="" WT_EXPOSURE="" SELECTED_STEM
 local MINIMUM_EXPOSURE="${MIN_XRT_EXPOSURE_TIME_SEC:-100}"

 if [ -s "$LEVEL2DIR/$PC_EVENT" ] && [ -s "$LEVEL2DIR/$PC_REGION" ] && [ -s "$LEVEL2DIR/$PC_EXPMAP" ];then
  PC_EXPOSURE=`get_xrt_cleaned_event_exposure_seconds "$LEVEL2DIR/$PC_EVENT"`
 elif [ -s "$LEVEL2DIR/$PC_EVENT" ];then
  echo "WARNING: PC event data exist for $OBSID, but the matching region or exposure map is missing" >> /dev/stderr
 fi
 if [ -s "$LEVEL2DIR/$WT_EVENT" ] && [ -s "$LEVEL2DIR/$WT_REGION" ] && [ -s "$LEVEL2DIR/$WT_EXPMAP" ];then
  WT_EXPOSURE=`get_xrt_cleaned_event_exposure_seconds "$LEVEL2DIR/$WT_EVENT"`
 elif [ -s "$LEVEL2DIR/$WT_EVENT" ];then
  echo "WARNING: WT event data exist for $OBSID, but the matching region or exposure map is missing" >> /dev/stderr
 fi

 XRT_SELECTED_MODE=`autoswift_xrt_select_mode "$REQUESTED_MODE" "$PC_EXPOSURE" "$WT_EXPOSURE" "$MINIMUM_EXPOSURE"` || return 1
 SELECTED_STEM=`autoswift_xrt_stem_for_mode "$XRT_SELECTED_MODE"` || return 1
 XRT_SELECTED_GRADE=`autoswift_xrt_grade_for_mode "$XRT_SELECTED_MODE" "${FILTER_GRADE:-}" "$XRT_PC_FILTER_GRADE" "$XRT_WT_FILTER_GRADE"` || return 1

 case "$XRT_SELECTED_MODE" in
  PC)
   XRT_SELECTED_EXPOSURE_SEC="$PC_EXPOSURE"
   XRT_SELECTED_EVENTFILE="$PC_EVENT"
   XRT_SELECTED_REGIONFILE="$PC_REGION"
   XRT_SELECTED_EXPFILE="$PC_EXPMAP"
   ;;
  WT)
   XRT_SELECTED_EXPOSURE_SEC="$WT_EXPOSURE"
   XRT_SELECTED_EVENTFILE="$WT_EVENT"
   XRT_SELECTED_REGIONFILE="$WT_REGION"
   XRT_SELECTED_EXPFILE="$WT_EXPMAP"
   ;;
 esac
 XRT_SELECTED_STEM="$SELECTED_STEM"
 export XRT_SELECTED_MODE XRT_SELECTED_EXPOSURE_SEC XRT_SELECTED_GRADE XRT_SELECTED_STEM
 export XRT_SELECTED_EVENTFILE XRT_SELECTED_REGIONFILE XRT_SELECTED_EXPFILE

 printf 'obsid\tmode\texposure_s\tevent_file\tgrade\tregion_file\texposure_map\n%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$OBSID" "$XRT_SELECTED_MODE" "$XRT_SELECTED_EXPOSURE_SEC" "$XRT_SELECTED_EVENTFILE" \
  "$XRT_SELECTED_GRADE" "$XRT_SELECTED_REGIONFILE" "$XRT_SELECTED_EXPFILE" \
  > "$LEVEL2DIR/xrt_selected_modes.pending.tsv"

 echo "Selected XRT $XRT_SELECTED_MODE mode for $OBSID: exposure=${XRT_SELECTED_EXPOSURE_SEC}s grade=$XRT_SELECTED_GRADE event=$XRT_SELECTED_EVENTFILE"
 return 0
}

function record_successful_xrt_mode_selection {
 if [ -z "$1" ];then
  echo "ERROR in record_successful_xrt_mode_selection(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID="$1"
 local LEVEL2DIR="$TOPDIR/${OBSID}_lev2"
 local PENDING_RECORD="$LEVEL2DIR/xrt_selected_modes.pending.tsv"
 local FINAL_RECORD="$LEVEL2DIR/xrt_selected_modes.tsv"
 if [ ! -s "$PENDING_RECORD" ] || [ "`wc -l < "$PENDING_RECORD"`" -ne 2 ];then
  echo "ERROR: incomplete XRT mode-selection record for $OBSID" >> /dev/stderr
  return 1
 fi
 mv "$PENDING_RECORD" "$FINAL_RECORD" || return 1
 tail -n 1 "$FINAL_RECORD" >> "$TOPDIR/autoswift__xrt_selected_modes.tsv" || return 1
 return 0
}

function create_xrt_image_from_event_file_and_extract_spectrum_with_xselect {
# TOPDIR=$PWD
 cd $TOPDIR
 if [ -z "$XRT_SELECTED_MODE" ] || [ -z "$XRT_SELECTED_GRADE" ];then
  echo "ERROR in create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): XRT mode has not been selected" >> /dev/stderr
  return 1
 fi
 if [ -z "$XSELECT_GOOD_PHA_RANGE" ];then
  echo "ERROR in create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): XSELECT_GOOD_PHA_RANGE is not set" >> /dev/stderr
  return 1
 fi
 if [ -z "$1" ];then
  echo "ERROR in create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 if [ ! -d $OBSID ] && [ ! -L $OBSID ];then
  echo "ERROR in create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): $OBSID is not a directory or symlink  PWD=$PWD !" >> /dev/stderr
  return 1
 fi
 #
 SOURCE_REGION_SIZE_PIX=20
 if [ ! -z "$2" ];then
  echo "create_xrt_image_from_event_file_and_extract_spectrum_with_xselect: the second argument is $2" >> /dev/stderr
  TEST=`echo "20<=$2 && $2<150" | bc -ql`
  if [ $TEST -eq 1 ];then
   SOURCE_REGION_SIZE_PIX="$2"
   echo "create_xrt_image_from_event_file_and_extract_spectrum_with_xselect: setting the new extraction region size $SOURCE_REGION_SIZE_PIX" >> /dev/stderr
  else
   echo "create_xrt_image_from_event_file_and_extract_spectrum_with_xselect: ERROR setting a custom extraction region size" >> /dev/stderr
  fi
 fi
 #
 echo "Creating XRT image $OBSID" >> /dev/stderr
 cd "$OBSID"_lev2
 local EVENTFILE="$XRT_SELECTED_EVENTFILE"
 local REGIONFILE="$XRT_SELECTED_REGIONFILE"
 local SELECTED_FILTER_GRADE="$XRT_SELECTED_GRADE"
 if [ ! -f "$EVENTFILE" ];then
  echo "ERROR: cannot find the selected $XRT_SELECTED_MODE event file $PWD/$EVENTFILE"
  cd $TOPDIR
  return 1
 fi
 if [ ! -f "$REGIONFILE" ];then
  echo "ERROR: cannot find the selected $XRT_SELECTED_MODE region file $PWD/$REGIONFILE"
  cd $TOPDIR
  return 1
 fi
 # Check exposure time
 XRT_EXPOSURE_TIME_SEC=`listhead "$EVENTFILE" | grep -m1 EXP | awk '{print $2}'`
 TEST=`echo "$XRT_EXPOSURE_TIME_SEC" "$MIN_XRT_EXPOSURE_TIME_SEC" | awk '{if ( $1 > $2 ) print 1 ;else print 0 }'`
 if [ $TEST -ne 1 ];then
  echo "The exposure time of $EVENTFILE is too short: $XRT_EXPOSURE_TIME_SEC sec < $MIN_XRT_EXPOSURE_TIME_SEC sec"
  cd $TOPDIR
  return 1
 fi
 #
 ### Offtopic: get observing date from event file
 OBSDATE=`listhead $EVENTFILE | grep DATE-OBS | head -n1 | awk '{print $2}' FS="'" | awk '{print $1}' FS='T'`
 echo "######## OBSDATE debug ######## 
 OBSDATE=#$OBSDATE#
listhead $EVENTFILE | grep DATE-OBS | head -n1 | awk '{print $2}' FS=\"'\" | awk '{print $1}' FS='T'
################################" >> /dev/stderr
 #
 export OBSDATE
 ### And time
 uvot_get_midexp_time $EVENTFILE
 ###
 ##################### HACK #####################
 #echo "CIRCLE (416.744525458846,471.536333946963,40)" > sw"$OBSID"xpcw3po.reg
 #echo "CIRCLE (489.999793008369,435.935800992047,40)" > sw"$OBSID"xpcw3po.reg
 #echo "CIRCLE(490.163633,435.894155,40)" > sw"$OBSID"xpcw3po.reg
 CIRCLECENTER_PIX=`cat "$REGIONFILE" | awk '{print $2}' FS='(' | awk '{print $1","$2}' FS=','`
 echo "CIRCLE ($CIRCLECENTER_PIX,$SOURCE_REGION_SIZE_PIX)" > src_xrt.reg
 REGIONFILE="src_xrt.reg"
 ################################################
 if [ ! -f $REGIONFILE ];then
  echo "ERROR: cannot find the region file $REGIONFILE"
  cd $TOPDIR
  return 1
 else
  echo "INFO create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): REGIONFILE= $REGIONFILE"
 fi 
 #if [ -f test.fit ];then
 # rm -f test.fit
 #fi
 #if [ -f spec.pha ];then
 # rm -f spec.pha
 #fi
 #if [ -f spec_limrange.pha ];then
 # rm -f spec_limrange.pha
 #fi
 #if [ -f spec_03_1keV.pha ];then
 # rm -f spec_03_1keV.pha
 #fi
 #if [ -f spec_1_10keV.pha ];then
 # rm -f spec_1_10keV.pha
 #fi
 for OLD_FILE_TO_REMOVE in test.fit spec.pha spec_limrange.pha spec_03_1keV.pha spec_1_10keV.pha spec_pha_debug.evt spec_limrange_pha_debug.evt mysession* ;do
  if [ -f "$OLD_FILE_TO_REMOVE" ];then
   rm -f "$OLD_FILE_TO_REMOVE"
  fi
 done
 echo "mysession
read events $EVENTFILE
.
yes
extract image
save image test.fit
filter region $REGIONFILE
filter grade $SELECTED_FILTER_GRADE
extract spectrum
save spectrum spec.pha
filter pha_cutoff 30 1000
extract event copyall=yes
save events spec_pha_debug.evt
no
$XSELECT_GOOD_PHA_RANGE
extract spectrum
save spectrum spec_limrange.pha
extract event copyall=yes
save events spec_limrange_pha_debug.evt
no
clear pha_cutoff
clear events
filter pha_cutoff 30 100
extract spectrum
save spectrum spec_03_1keV.pha
extract event copyall=yes
save events spec_03_1keV_pha_debug.evt
no
clear pha_cutoff
clear events
filter pha_cutoff 100 1000
extract spectrum
save spectrum spec_1_10keV.pha
extract event copyall=yes
save events spec_1_10keV_pha_debug.evt
no
clear pha_cutoff
clear events
filter pha_cutoff 0 29
extract event copyall=yes
save events spec_bad_ch0-29_debug.evt
no
clear pha_cutoff
clear events
filter pha_cutoff 1000 1023
extract event copyall=yes
save events spec_bad_ch1000-1023_debug.evt
no
exit
no
" > xselect.in
 echo "INFO create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): preparing to run xselect"
 cat xselect.in
 xselect < xselect.in > xselect.out
 if [ $? -ne 0 ];then
  echo "ERROR in create_xrt_image_from_event_file_and_extract_spectrum_with_xselect(): error running xselect"
  cd $TOPDIR
  return 1
 fi
 # Check that the extracted spectrum actually contains counts: a WT-mode
 # observation may have zero counts at the source position when the source
 # falls outside the narrow WT window. Bail out with a clear message instead
 # of failing later with confusing division-by-zero and missing-file errors.
 SPECTRUM_COUNTS=`grep 'Spectrum ' xselect.out | head -n1 | awk '{print $3}'`
 if [ "$SPECTRUM_COUNTS" = "0" ];then
  echo "WARNING: zero counts in the source extraction region of $EVENTFILE
(the source may be outside the WT window or the exposure is unusable) - skipping this observation!" >> /dev/stderr
  cd $TOPDIR
  return 1
 fi
 # Visual check
 ################
 # Load results of previous visual check
 touch $TOPDIR/autoswift_obsid_xrt_answers.txt
 grep --quiet "$OBSID" $TOPDIR/autoswift_obsid_xrt_answers.txt
 if [ $? -eq 0 ];then
  RECORDED_XRT_ANSWER_FOR_THIS_OBSID=`grep "$OBSID" $TOPDIR/autoswift_obsid_xrt_answers.txt | awk '{print $2}' | tail -n1`
  echo "DEBUG: RECORDED_XRT_ANSWER_FOR_THIS_OBSID=$RECORDED_XRT_ANSWER_FOR_THIS_OBSID"
  if [ "$RECORDED_XRT_ANSWER_FOR_THIS_OBSID" == "yes" ] || [ "$RECORDED_XRT_ANSWER_FOR_THIS_OBSID" == "no" ] ;then
   XRT_ANSWER="$RECORDED_XRT_ANSWER_FOR_THIS_OBSID"
   GOT_XRT_ANSWER_FOR_OBSID="$OBSID"
  fi
 fi
 ################
 # GOT_XRT_ANSWER_FOR_OBSID will make sure we'll not ask user about the same OBSID twice,
 # as the function is run twice for each obsid
 if [ ! -z "$FORCE_XRT_ANSWER" ] ;then
  if [ "$FORCE_XRT_ANSWER" != "yes" ] && [ "$FORCE_XRT_ANSWER" != "no" ];then
   echo "ERROR: FORCE_XRT_ANSWER must be yes or no (got '$FORCE_XRT_ANSWER')" >> /dev/stderr
   cd "$TOPDIR"
   return 1
  fi
  echo "WARNING: setting the XRT detection to '$FORCE_XRT_ANSWER'" >> /dev/stderr
  XRT_ANSWER="$FORCE_XRT_ANSWER"
 else
  if [ "$GOT_XRT_ANSWER_FOR_OBSID" == "$OBSID" ] ;then
   XRT_ANSWER="$XRT_ANSWER"
  else
   if autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ ! -t 0 ];then
    echo "ERROR: no saved XRT detection answer for $OBSID; add 'yes' or 'no' to autoswift_obsid_xrt_answers.txt" >> /dev/stderr
    cd "$TOPDIR"
    return 1
   fi
   ds9 -scale mode minmax test.fit -region $REGIONFILE &
   while true ;do
    echo "### Is the source visible? (yes/no)"
    read XRT_ANSWER
    if [ "yes" = "$XRT_ANSWER" ] || [ "y" = "$XRT_ANSWER" ] || [ "ys" = "$XRT_ANSWER" ] || [ "Yes" = "$XRT_ANSWER" ] || [ "YES" = "$XRT_ANSWER" ] ;then
     XRT_ANSWER="yes"
     export GOT_XRT_ANSWER_FOR_OBSID="$OBSID"
     echo "$OBSID  $XRT_ANSWER" >> $TOPDIR/autoswift_obsid_xrt_answers.txt
     break
    elif [ "no" = "$XRT_ANSWER" ] || [ "n" = "$XRT_ANSWER" ] || [ "N" = "$XRT_ANSWER" ] || [ "NO" = "$XRT_ANSWER" ] ;then
     XRT_ANSWER="no"
     export GOT_XRT_ANSWER_FOR_OBSID="$OBSID"
     echo "$OBSID  $XRT_ANSWER" >> $TOPDIR/autoswift_obsid_xrt_answers.txt
     break
    fi
   done
  fi
 fi # if [ ! -z "$FORCE_XRT_ANSWER" ] ;then
 export XRT_ANSWER
 echo "  ### Report from create_xrt_image_from_event_file_and_extract_spectrum_with_xselect() XRT_ANSWER=$XRT_ANSWER" >> /dev/stderr
 #
 cd $TOPDIR
 return 0
}

function stage_xrt_response_file {
 if [ -z "$1" ] || [ -z "$2" ];then
  echo "ERROR in stage_xrt_response_file(): source and destination are required" >> /dev/stderr
  return 1
 fi
 local SOURCE_RMF="$1"
 local DESTINATION_RMF="$2"
 case "$SOURCE_RMF" in
  http://*|https://*)
   if ! ftcopy "$SOURCE_RMF" "$DESTINATION_RMF" clobber=yes;then
    echo "ERROR: cannot retrieve remote CALDB RMF $SOURCE_RMF" >> /dev/stderr
    return 1
   fi
   ;;
  *)
   if [ ! -s "$SOURCE_RMF" ];then
    echo "ERROR: cannot find the RMF file $SOURCE_RMF" >> /dev/stderr
    return 1
   fi
   if [ ! "$SOURCE_RMF" -ef "$DESTINATION_RMF" ];then
    cp -v "$SOURCE_RMF" "$DESTINATION_RMF" || return 1
   fi
   ;;
 esac
 if [ ! -s "$DESTINATION_RMF" ];then
  echo "ERROR: the staged RMF file is missing or empty: $DESTINATION_RMF" >> /dev/stderr
  return 1
 fi
 return 0
}

function create_calibration_files_and_bin_xrt_spectrum {
# TOPDIR=$PWD
 if [ -z "$1" ];then
  echo "ERROR in create_calibration_files_and_bin_xrt_spectrum(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 if [ ! -d $OBSID ] && [ ! -L $OBSID ];then
  echo "ERROR in create_calibration_files_and_bin_xrt_spectrum(): $OBSID is not a directory or symlink  PWD=$PWD !" >> /dev/stderr
  return 1
 fi
 echo "Creating calibration files $OBSID" >> /dev/stderr
 cd "$OBSID"_lev2
 local EXPFILE="$XRT_SELECTED_EXPFILE"
 if [ -z "$EXPFILE" ] || [ ! -f "$EXPFILE" ];then
  echo "ERROR in create_calibration_files_and_bin_xrt_spectrum(): cannot find the selected $XRT_SELECTED_MODE exposure file $EXPFILE"
  cd $TOPDIR ; return 1
 fi
 ##
 if [ -f spec.arf ];then
  rm -f spec.arf
 fi
 ##
# RMFFILE=`echo "$EXPFILE
# spec.pha
#yes
#spec.arf
#-1
#-1
#" | xrtmkarf | grep '\.rmf' | head -n1 | awk '{print $2}' FS="'"`
 echo "$EXPFILE
spec.pha
yes
spec.arf
-1
-1
" > xrtmkarf.input
 xrtmkarf clobber=yes < xrtmkarf.input > xrtmkarf.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s spec.arf ];then
  echo "ERROR: spec.arf was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 RMFFILE=`grep '\.rmf' xrtmkarf.output | head -n1 | awk '{print $2}' FS="'"`
 BASERMFFILE=`basename "$RMFFILE"`
 echo "RMF file $BASERMFFILE"
 if ! stage_xrt_response_file "$RMFFILE" "$BASERMFFILE";then
  cd $TOPDIR ; return 1
 fi
 ### Save the countrate correction factor (to be applied to the Net count rate reported by Xspec)
 cat xrtmkarf.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf\n",100/$7}' > xspec_count_rate_correction_factor.txt 
 ###
 ### Note that the spectra constructed for limited-energy-range event files
 ### are not suitable for spectral analysis!!!
 # Now the same for hte limited energy range
 echo "$EXPFILE
spec_limrange.pha
yes
spec_limrange.arf
-1
-1
" > xrtmkarf_limrange.input
 xrtmkarf clobber=yes < xrtmkarf_limrange.input > xrtmkarf_limrange.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf_limrange" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 cat xrtmkarf_limrange.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf\n",100/$7}' > xspec_count_rate_correction_factor__limrange.txt 

 # Repeat the above for the soft and hard bands separately
 echo "$EXPFILE
spec_03_1keV.pha
yes
spec_03_1keV.arf
-1
-1
" > xrtmkarf_03_1keV.input
 xrtmkarf clobber=yes < xrtmkarf_03_1keV.input > xrtmkarf_03_1keV.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf_03_1keV" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s spec_03_1keV.arf ];then
  echo "ERROR: spec_03_1keV.arf was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 cat xrtmkarf_03_1keV.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf\n",100/$7}' > xspec_count_rate_correction_factor__03_1keV.txt 
 echo "$EXPFILE
spec_1_10keV.pha
yes
spec_1_10keV.arf
-1
-1
" > xrtmkarf_1_10keV.input
 xrtmkarf clobber=yes < xrtmkarf_1_10keV.input > xrtmkarf_1_10keV.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf_1_10keV" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s spec_1_10keV.arf ];then
  echo "ERROR: spec_1_10keV.arf was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 cat xrtmkarf_1_10keV.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf\n",100/$7}' > xspec_count_rate_correction_factor__1_10keV.txt 
 ### Group the spectrum
 if [ -f grouped_spec.pha ];then
  rm -f grouped_spec.pha
 fi
 if [ "$XSPEC_STAT" = "chi" ];then
  if [ -z "$GROUP_MIN" ];then
   GROUP_MIN=9
  fi
 else
  GROUP_MIN=1
 fi
 echo "spec.pha
grouped_spec.pha
chkey ancrfile spec.arf
chkey respfile $BASERMFFILE
$GRPPHA_FLAG_BAD_CHANNELS
group min $GROUP_MIN
exit
" > grppha_in.txt 
 grppha < grppha_in.txt > grppha_out.txt
 if [ $? -ne 0 ];then
  echo "ERROR: running grppha" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s grouped_spec.pha ];then
  echo "ERROR: grouped_spec.pha was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ###
 cd $TOPDIR
 return 0
}

function process_single_observation {
 if [ -z "$1" ];then
  echo "ERROR in process_single_observation(): OBSID is not specified" >> /dev/stderr
  return 1
 fi
 local OBSID=$1
 local XRT_REQUESTED_MODE XRT_PIPELINE_DATAMODE_ARGUMENT XRT_MODE_OVERRIDE
 local XRT_SELECTED_MODE="" XRT_SELECTED_EXPOSURE_SEC="" XRT_SELECTED_GRADE="" XRT_SELECTED_STEM=""
 local XRT_SELECTED_EVENTFILE="" XRT_SELECTED_REGIONFILE="" XRT_SELECTED_EXPFILE=""
 XRT_MODE_OVERRIDE="${AUTOSWIFT_XRT_MODE:-${XRT_DATAMODE:-}}"
 XRT_REQUESTED_MODE=`autoswift_xrt_normalize_mode "${XRT_MODE_OVERRIDE:-${XRTPIPELINE_DATAMODE:-AUTO}}"` || return 1
 XRT_PIPELINE_DATAMODE_ARGUMENT="$XRTPIPELINE_DATAMODE"
 if [ ! -z "$XRT_MODE_OVERRIDE" ];then
  case "$XRT_REQUESTED_MODE" in
   AUTO) XRT_PIPELINE_DATAMODE_ARGUMENT="" ;;
   PC|WT) XRT_PIPELINE_DATAMODE_ARGUMENT="datamode=$XRT_REQUESTED_MODE" ;;
  esac
 fi
 if [ ! -d $OBSID ] && [ ! -L $OBSID ];then
  echo "ERROR in process_single_observation(): $OBSID is not a directory or symlink  PWD=$PWD !" >> /dev/stderr
  return 1
 fi
 echo "Processing observation $OBSID" >> /dev/stderr
 # get_object_name_ra_dec_from_uvot_or_xrt() sets $OBJNAME $OBJ_RA $OBJ_DEC
 echo "

################################### get_object_name_ra_dec_from_uvot_or_xrt $OBSID ################################### 
 
 "
 get_object_name_ra_dec_from_uvot_or_xrt $OBSID
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running get_object_name_ra_dec_from_uvot_or_xrt()" >> /dev/stderr
  return 1
 fi
 echo "Observed target: $OBJNAME $OBJ_RA $OBJ_DEC"
 XRT_OUTPUT_DIR="$OBSID"_lev2
 if [ -d "$XRT_OUTPUT_DIR" ];then
  rm -rf "$XRT_OUTPUT_DIR"
  #### DO NOT RECOMPUTE!!!!
  #return 0
 fi
 ######################################
 # Set the energy range
 if [ -z "$XSPEC_IGNORE_ENERGY_RANGE" ];then
  echo "ERROR in process_single_observation(): XSPEC_IGNORE_ENERGY_RANGE is not set!"
  return 1
 fi
 XSELECT_GOOD_PHA_RANGE=`echo "$XSPEC_IGNORE_ENERGY_RANGE" | awk -F'-' '{print $2}' | awk '{printf "filter pha_cutoff %.0f %.0f", $1*100, $2*100}'`
 GLOBAL_ENERGY_RANGE_LOW_KEV=`echo "$XSPEC_IGNORE_ENERGY_RANGE" | awk -F'-' '{print $2}' | awk '{print $1}'`
 GLOBAL_ENERGY_RANGE_HIGH_KEV=`echo "$XSPEC_IGNORE_ENERGY_RANGE" | awk -F'-' '{print $2}' | awk '{print $2}'`
 echo "##### Set energy range and PHA channel range: 
$XSPEC_IGNORE_ENERGY_RANGE
$XSELECT_GOOD_PHA_RANGE"
 ######################################
 ########## Run XRT pipeline ##########
 echo "

################################### xrtpipeline ################################### 
 
 "
 #xrtpipeline obsmode=POINTING datamode=PC  createexpomap=yes useexpomap=yes indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 # mkfgtiexpr=NONE
 #xrtpipeline                  datamode=PC  createexpomap=yes useexpomap=yes             indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 #xrtpipeline                  datamode=PC  createexpomap=yes useexpomap=yes psfflag=yes indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 #xrtpipeline                  datamode=PC  createexpomap=yes useexpomap=yes psfflag=yes indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 #xrtpipeline                               createexpomap=yes useexpomap=yes psfflag=yes indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 echo xrtpipeline  $XRTPIPELINE_OBSMODE $XRT_PIPELINE_DATAMODE_ARGUMENT  createexpomap=yes useexpomap=yes psfflag=yes indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 xrtpipeline  $XRTPIPELINE_OBSMODE $XRT_PIPELINE_DATAMODE_ARGUMENT  createexpomap=yes useexpomap=yes psfflag=yes indir="$OBSID" outdir="$XRT_OUTPUT_DIR" steminputs=sw$OBSID srcra="$OBJ_RA" srcdec="$OBJ_DEC"  cleanup=no clobber=yes
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running xrtpipeline" >> /dev/stderr
  return 1
 else
  echo "
  
####################### xrtpipeline seems to be a success #######################
  
  "  
 fi
 select_xrt_mode_for_observation "$OBSID" "$XRT_REQUESTED_MODE"
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation(): cannot select a usable XRT PC/WT mode for $OBSID" >> /dev/stderr
  return 1
 fi
 ########## Further processing ##########
 echo "

################################### create_xrt_image_from_event_file_and_extract_spectrum_with_xselect $OBSID ################################### 
 
 "
 create_xrt_image_from_event_file_and_extract_spectrum_with_xselect $OBSID
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running create_xrt_image_from_event_file_and_extract_spectrum_with_xselect()" >> /dev/stderr
  return 1
 else
  echo "
  
####################### done with create_xrt_image_from_event_file_and_extract_spectrum_with_xselect #######################
  
  "
 fi
 echo "

################################### create_calibration_files_and_bin_xrt_spectrum $OBSID ################################### 
 
 "
 create_calibration_files_and_bin_xrt_spectrum $OBSID
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running create_calibration_files_and_bin_xrt_spectrum()" >> /dev/stderr
  return 1
 else
  echo "

################################### done with create_calibration_files_and_bin_xrt_spectrum ################################### 
 
 "
 fi
 # Will use $OBJ_RA $OBJ_DEC and set $LAB_NH
 echo "

################################### get_NH_from_LAB ################################### 
 
 "
 get_NH_from_LAB
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running get_NH_from_LAB()" >> /dev/stderr
  return 1
 fi
 # Preliminary Xspec run to get the the idea of the count rate and determine the correct extraction region and binning
 export RUN_XSPEC_PRELIMINARY=1
 run_xspec $OBSID
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running run_xspec()" >> /dev/stderr
  return 1
 fi
 unset RUN_XSPEC_PRELIMINARY
 # Check if there are counts within the extraction region
 XSPEC_NET_COUNTRATE=`echo $XSPEC_NET_COUNTRATE_AND_ERR | awk '{printf "%.4f",$1}'`
 ####### Select source extraction region size #######
 #TEST=`echo "$XSPEC_NET_COUNTRATE<0.0001" | bc -ql`
 TEST=`echo "$XSPEC_NET_COUNTRATE<0.0001" | awk -F'<' '{if ( $1 < $2 ) print 1 ;else print 0 }'`
 if [ $TEST -eq 1 ];then
  # Double size for super-low countrate
  XRT__SOURCE_REGION_SIZE_PIX=40
 else
  # The normal source extraction region size
  XRT__SOURCE_REGION_SIZE_PIX=20
 fi
 ####### Select binning and stats #######
 # TBA
 ####################################################
# if [ $TEST -eq 1 ];then
 # Final Xspec run
 echo "

################################### create_xrt_image_from_event_file_and_extract_spectrum_with_xselect $OBSID $XRT__SOURCE_REGION_SIZE_PIX ################################### 
 
 "
 create_xrt_image_from_event_file_and_extract_spectrum_with_xselect $OBSID $XRT__SOURCE_REGION_SIZE_PIX
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running create_xrt_image_from_event_file_and_extract_spectrum_with_xselect()" >> /dev/stderr
  return 1
 fi
 echo "

################################### create_calibration_files_and_bin_xrt_spectrum $OBSID ################################### 
 
 "
 create_calibration_files_and_bin_xrt_spectrum $OBSID
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running create_calibration_files_and_bin_xrt_spectrum()" >> /dev/stderr
  return 1
 fi
 # we already set n_HI above  
 # Will use $OBJ_RA $OBJ_DEC and set $LAB_NH
 #get_NH_from_LAB
 #if [ $? -ne 0 ];then
 # echo "ERROR in process_single_observation() while running get_NH_from_LAB()" >> /dev/stderr
 # return 1
 #fi
 export RUN_XSPEC_PRELIMINARY=0
 run_xspec $OBSID
 if [ $? -ne 0 ];then
  echo "ERROR in process_single_observation() while running run_xspec()" >> /dev/stderr
  return 1
 fi
 unset RUN_XSPEC_PRELIMINARY
# fi
 
 # Process UVOT images unless this is an XRT-only run.
 if ! autoswift_flag_is_enabled "${AUTOSWIFT_XRT_ONLY:-}";then
  echo "

################################### process_uvot_images $OBSID ################################### 
 
 "
  process_uvot_images $OBSID
  if [ $? -ne 0 ];then
   echo "ERROR in process_single_observation() while running process_uvot_images()" >> /dev/stderr
   #return 1
  fi
 fi
 
 # Report. Publish the mode record only after the complete XRT visit succeeds,
 # so failed visits cannot enter the aggregate table or a later stack.
 if ! verbal_description > "$OBSID"_lev2/autoswift_summary.txt;then
  echo "ERROR in process_single_observation() while running verbal_description()" >> /dev/stderr
  return 1
 fi
 cat "$OBSID"_lev2/autoswift_summary.txt
 if ! record_successful_xrt_mode_selection "$OBSID";then
  echo "ERROR in process_single_observation() while recording the selected XRT mode" >> /dev/stderr
  return 1
 fi
 
 return 0
}

function stack_all_pc_data {

 local STACK_FILTER_GRADE
 local STACKED_VISIT_COUNT=0
 STACK_FILTER_GRADE=`autoswift_xrt_grade_for_mode PC "${FILTER_GRADE:-}" "$XRT_PC_FILTER_GRADE" "$XRT_WT_FILTER_GRADE"` || return 1

 if [ -d stacked_xrt_observation ];then
  rm -rf stacked_xrt_observation/
 fi
 mkdir stacked_xrt_observation
 for LEVEL2DIR in 0*_lev2 ;do
  if [ ! -d "$LEVEL2DIR" ];then
   continue
  fi
  OBSID="${LEVEL2DIR/_lev2/}"
  local SELECTION_RECORD="$LEVEL2DIR/xrt_selected_modes.tsv"
  local SELECTED_MODE SELECTED_EVENT_FILE SELECTED_EXPOSURE_MAP
  SELECTED_MODE=`autoswift_xrt_selected_mode_from_record "$SELECTION_RECORD"`
  if [ "$SELECTED_MODE" != "PC" ];then
   continue
  fi
  SELECTED_EVENT_FILE=`awk -F'\t' 'NR == 2 {print $4}' "$SELECTION_RECORD"`
  SELECTED_EXPOSURE_MAP=`awk -F'\t' 'NR == 2 {print $7}' "$SELECTION_RECORD"`
  if [ ! -f "$LEVEL2DIR/$SELECTED_EVENT_FILE" ] || [ ! -f "$LEVEL2DIR/$SELECTED_EXPOSURE_MAP" ];then
   echo "WARNING: skipping $OBSID in the PC stack because its selected event file or exposure map is missing" >> /dev/stderr
   continue
  fi
  cp -v "$LEVEL2DIR/$SELECTED_EVENT_FILE" "$LEVEL2DIR/$SELECTED_EXPOSURE_MAP" stacked_xrt_observation
  STACKED_VISIT_COUNT=$((STACKED_VISIT_COUNT+1))
 done
 if [ "$STACKED_VISIT_COUNT" -eq 0 ];then
  echo "No successfully processed PC observations selected for stacking"
  rmdir stacked_xrt_observation
  return 0
 fi
 TOPDIR=$PWD
 cd stacked_xrt_observation
 # 
 echo "mysession" > combo.xselect
 FIRST_EVENT_FILE=`ls sw*xpcw3po_cl.evt | head -n1`
 if [ ! -s "$FIRST_EVENT_FILE" ];then
  echo "No PC event files for stacking"
  return 1 
 fi
 
 echo "read events $FIRST_EVENT_FILE
.
yes" >> combo.xselect
 for EVENT_FILE in sw*xpcw3po_cl.evt ;do
  if [ "$EVENT_FILE" == "$FIRST_EVENT_FILE" ];then
   continue
  fi
  if [ ! -f "$EVENT_FILE" ];then
   continue
  fi
  echo "read events $EVENT_FILE" >> combo.xselect
 done
 # Just in case
 if [ -f combo.evt ];then
  rm -f combo.evt
 fi
 if [ -f combo.fit ];then
  rm -f combo.fit
 fi
 # The many white spaces are to circumvent the silly 'More?' thing!
 # The copyall=yes ensures the bad pixel extension will be written to the new file. 
 echo "

















extract events copyall=yes
save events combo.evt
yes
exit
no" >> combo.xselect
 xselect < combo.xselect
 # Check exposure time
 XRT_EXPOSURE_TIME_SEC=`listhead combo.evt | grep -m1 EXP | awk '{print $2}'`
 TEST=`echo "$XRT_EXPOSURE_TIME_SEC" "$MIN_XRT_EXPOSURE_TIME_SEC" | awk '{if ( $1 > $2 ) print 1 ;else print 0 }'`
 if [ $TEST -ne 1 ];then
  echo "The exposure time of $EVENTFILE is too short: $XRT_EXPOSURE_TIME_SEC sec < $MIN_XRT_EXPOSURE_TIME_SEC sec"
  return 1
 fi
 #
 # Prepare region file
 echo "mysession
read events combo.evt
.
yes
extract image
save image combo.fit
exit
no" | xselect
 command -v $SKY2XY &>/dev/null
 if [ $? -ne 0 ];then
  echo "ERROR: please install $SKY2XY from WCSTools" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ##################### HACK #####################
 ########### Custom extraction region for PS18kh ###########
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,52.462232,64.205216)",$4,$5}' > bck_xrt.reg 
 ########### Extraction regions from the per-directory target configuration ###########
 if [ "$TARGET_CONFIG_LOADED" = "1" ];then
  : ${XRT_STACKED_SRC_RADIUS_PIX="20"}
  : ${XRT_STACKED_BKG_INNER_PIX="30"}
  : ${XRT_STACKED_BKG_OUTER_PIX="80"}
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk -v r="$XRT_STACKED_SRC_RADIUS_PIX" '{printf "circle(%lf,%lf,%s)",$5,$6,r}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk -v r1="$XRT_STACKED_BKG_INNER_PIX" -v r2="$XRT_STACKED_BKG_OUTER_PIX" '{printf "annulus(%lf,%lf,%s,%s)",$5,$6,r1,r2}' > bck_xrt.reg
 ########### Custom extraction region for ASASSN-19hl ###########
 elif [ "$OBJNAME" = "ASASSN-19hl" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,30,190)",$4,$5}' > bck_xrt.reg
 #fi
 ########### Custom extraction region for OGLE17aaj ###########
 elif [ "$OBJNAME" = "OGLE17aaj" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,30,65)",$4,$5}' > bck_xrt.reg
 #fi
 ########### Custom extraction region for OGLE17aaj ###########
 elif [ "$OBJNAME" = "OGLE17jei" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'J2000' | awk '{printf "circle(%lf,%lf,40)",$5,$6}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'J2000' | awk '{printf "annulus(%lf,%lf,50,75)",$5,$6}' > bck_xrt.reg 
  echo "###################### OGLE17jei ######################"
  cat src_xrt.reg
  echo "###################### OGLE17jei ######################"
  cat bck_xrt.reg
  echo "###################### OGLE17jei ######################"
 #fi
 ########### Custom extraction region for ASASSN-18fv ###########
 elif [ "$OBJNAME" = "ASASSN-18fv" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,77,101)",$4,$5}' > bck_xrt.reg 
 ########### Custom extraction region for PGIR ###########
 elif [ "$OBJNAME" = "J210918.7+481006" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,60,80)",$4,$5}' > bck_xrt.reg 
 elif [ "$OBJNAME" = "PNVJ17580848-3005376" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "circle(%lf,%lf,20)",$5,$6}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,25,50)",$5,$6}' > bck_xrt.reg 
 elif [ "$OBJNAME" = "PNVJ14372177-5847400" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "circle(%lf,%lf,20)",$5,$6}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,30,65)",$5,$6}' > bck_xrt.reg 
 #elif [ "$OBJNAME" = "TCPJ17234205-3103072" ] ;then
 # $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,8,30)",$5,$6}' > src_xrt.reg
 # $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,30,80)",$5,$6}' > bck_xrt.reg 
 #fi
 ########### Large extraction regions ###########
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,40)",$4,$5}' > src_xrt.reg
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,50,90)",$4,$5}' > bck_xrt.reg 
 ########### Standard extraction regions ###########
 else
  #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,30,80)",$4,$5}' > bck_xrt.reg 
  command -v $SKY2XY
  echo $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" > test.txt
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk -F'->' '{print $2}' | awk '{printf "circle(%lf,%lf,20)",$1,$2}' > test_xx.txt
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "circle(%lf,%lf,20)",$5,$6}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,30,80)",$5,$6}' > bck_xrt.reg 
 fi
 ##############
 if [ ! -z "$FORCE_XRT_ANSWER_STACKED" ];then
  # autoswift_target.conf requests a fixed detection answer for the stacked image
  FORCE_XRT_ANSWER="$FORCE_XRT_ANSWER_STACKED"
 elif [ ! -z "$FORCE_XRT_ANSWER" ];then
  # Always ask about the stacked image even if the per-observation answer is forced:
  # OGLE17aaj is not visible in individual observations but is detected in the stacked XRT image!
  unset FORCE_XRT_ANSWER
 fi
##############
 # Visual check
 if [ -z "$FORCE_XRT_ANSWER" ];then
  if autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ ! -t 0 ];then
   echo "ERROR: FORCE_XRT_ANSWER_STACKED=yes|no is required for non-interactive stacking" >> /dev/stderr
   cd "$TOPDIR"
   return 1
  fi
  ds9 -scale mode minmax combo.fit -region src_xrt.reg -region bck_xrt.reg &
  while true ;do
   echo "Is the source visible? (yes/no)"
   read XRT_ANSWER
   if [ "yes" = "$XRT_ANSWER" ] || [ "y" = "$XRT_ANSWER" ] || [ "ys" = "$XRT_ANSWER" ] || [ "Yes" = "$XRT_ANSWER" ] || [ "YES" = "$XRT_ANSWER" ] ;then
    XRT_ANSWER="yes"
    break
   elif [ "no" = "$XRT_ANSWER" ] || [ "n" = "$XRT_ANSWER" ] || [ "N" = "$XRT_ANSWER" ] || [ "NO" = "$XRT_ANSWER" ] ;then
    XRT_ANSWER="no"
    break
   fi
  done
 else
  if [ "$FORCE_XRT_ANSWER" != "yes" ] && [ "$FORCE_XRT_ANSWER" != "no" ];then
   echo "ERROR: FORCE_XRT_ANSWER_STACKED must be yes or no (got '$FORCE_XRT_ANSWER')" >> /dev/stderr
   cd "$TOPDIR"
   return 1
  fi
  echo "WARNING: setting the XRT detection to '$FORCE_XRT_ANSWER'" >> /dev/stderr
  XRT_ANSWER="$FORCE_XRT_ANSWER"
 fi
 # Just in case
 if [ -f spec.pha ];then
  rm -f spec.pha
 fi
 if [ -f background.pha ];then
  rm -f background.pha
 fi
 #
 export XRT_ANSWER
 #
 # Extract combined spectrum
 echo "mysession
read events combo.evt
.
yes
filter region src_xrt.reg
filter grade $STACK_FILTER_GRADE
extract spectrum 
save spectrum spec.pha
$XSELECT_GOOD_PHA_RANGE
extract spectrum
save spectrum spec_limrange.pha
exit
no" | xselect
 # Extract combined background spectrum
 echo "mysession
read events combo.evt
.
yes
filter region bck_xrt.reg
filter grade $STACK_FILTER_GRADE
extract spectrum 
save spectrum background.pha
$XSELECT_GOOD_PHA_RANGE
extract spectrum
save spectrum background_limrange.pha
exit
no" | xselect
 # Construct combined exposure map with ximage
 FIRST_INDIVIUAL_EXPOSURE_MAP=`ls sw*xpcw3po_ex.img | head -n1`
 echo "read $FIRST_INDIVIUAL_EXPOSURE_MAP" > combo.ximage
 for INDIVIUAL_EXPOSURE_MAP in sw*xpcw3po_ex.img ;do
  if [ "$INDIVIUAL_EXPOSURE_MAP" == "$FIRST_INDIVIUAL_EXPOSURE_MAP" ];then
   continue
  fi
  if [ ! -f "$INDIVIUAL_EXPOSURE_MAP" ];then
   continue
  fi
  echo "read $INDIVIUAL_EXPOSURE_MAP
sum_ima"
 done >> combo.ximage
 #
 if [ -f combo_ex.img ];then
  rm -f combo_ex.img
 fi
 #
 echo "save_ima
write_ima/file=\"combo_ex.img\" template=all
exit" >> combo.ximage
 ximage < combo.ximage
 #
 if [ -f spec.arf ];then
  rm -f spec.arf
 fi
 #
 echo "combo_ex.img
spec.pha
yes
spec.arf
-1
-1
" > xrtmkarf.input
 xrtmkarf < xrtmkarf.input > xrtmkarf.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s spec.arf ];then
  echo "ERROR: spec.arf was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 RMFFILE=`grep '\.rmf' xrtmkarf.output | head -n1 | awk '{print $2}' FS="'"`
 BASERMFFILE=`basename "$RMFFILE"`
 echo "RMF file $BASERMFFILE"
 if ! stage_xrt_response_file "$RMFFILE" "$BASERMFFILE";then
  cd $TOPDIR ; return 1
 fi
 cat xrtmkarf.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf",100/$7}' > xspec_count_rate_correction_factor.txt 
 #
 echo "combo_ex.img
spec_limrange.pha
yes
spec_limrange.arf
-1
-1
" > xrtmkarf_limrange.input
 xrtmkarf < xrtmkarf_limrange.input > xrtmkarf_limrange.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ### Save the countrate correction factor (to be applied to the Net count rate reported by Xspec)
 cat xrtmkarf_limrange.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf",100/$7}' > xspec_count_rate_correction_factor__limrange.txt
 ### Group the spectrum
 if [ -z "$GROUP_MIN_STACKED_SPECTRUM" ];then
  GROUP_MIN_STACKED_SPECTRUM=25
 fi
 #
 if [ -f grouped_spec.pha ];then
  rm -f grouped_spec.pha
 fi
 #
 echo "spec.pha
grouped_spec.pha
chkey backfile background.pha
chkey ancrfile spec.arf
chkey respfile $BASERMFFILE
$GRPPHA_FLAG_BAD_CHANNELS
group min $GROUP_MIN_STACKED_SPECTRUM
exit
" > grppha_in.txt
 grppha < grppha_in.txt > grppha_out.txt
 if [ $? -ne 0 ];then
  echo "ERROR: running grppha" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s grouped_spec.pha ];then
  echo "ERROR: grouped_spec.pha was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ###
 #
 if [ -f grouped_spec_limrange.pha ];then
  rm -f grouped_spec_limrange.pha
 fi
 #
 echo "spec_limrange.pha
grouped_spec_limrange.pha
chkey backfile background_limrange.pha
chkey ancrfile spec_limrange.arf
chkey respfile $BASERMFFILE
$GRPPHA_FLAG_BAD_CHANNELS
group min $GROUP_MIN_STACKED_SPECTRUM
exit
" > grppha_limrange_in.txt
 grppha < grppha_limrange_in.txt > grppha_limrange_out.txt
 if [ $? -ne 0 ];then
  echo "ERROR: running grppha" >> /dev/stderr
  return 1
 fi
 if [ ! -s grouped_spec_limrange.pha ];then
  echo "ERROR: grouped_spec_limrange.pha was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ###
 FIRSTSTACKXRTDATE=`for EVENTFILE in *_cl.evt ;do listhead $EVENTFILE | grep DATE-OBS | head -n1 | awk '{print $2}' FS="'" | awk '{print $1}' FS='T' ;done | sort | head -n1`
 LASTSTACKXRTDATE=`for EVENTFILE in *_cl.evt ;do listhead $EVENTFILE | grep DATE-OBS | head -n1 | awk '{print $2}' FS="'" | awk '{print $1}' FS='T' ;done | sort | tail -n1`
 export FIRSTSTACKXRTDATE
 export LASTSTACKXRTDATE
 ###
 cd $TOPDIR
 # Will use $OBJ_RA $OBJ_DEC and set $LAB_NH
 get_NH_from_LAB
 if [ $? -ne 0 ];then
  echo "ERROR in get_NH_from_LAB() 01" >> /dev/stderr
  #return 1
 fi
 ######
 
 ######
 # Run Xspec
 export RUN_XSPEC_PRELIMINARY=0
 run_xspec stacked_xrt_observation
 if [ $? -ne 0 ];then
  echo "ERROR in run_xspec() stacked_xrt_observation" >> /dev/stderr
  return 1
 fi
 unset RUN_XSPEC_PRELIMINARY
 # Report
 OBSID="stacked_xrt_observation"
 export OBSID
 if ! verbal_description > stacked_xrt_observation/autoswift_summary.txt;then
  echo "ERROR in verbal_description() stacked_xrt_observation" >> /dev/stderr
  return 1
 fi
 cat stacked_xrt_observation/autoswift_summary.txt

 return 0
}

function stack_all_wt_data {

 local STACK_FILTER_GRADE
 local STACKED_VISIT_COUNT=0
 STACK_FILTER_GRADE=`autoswift_xrt_grade_for_mode WT "${FILTER_GRADE:-}" "$XRT_PC_FILTER_GRADE" "$XRT_WT_FILTER_GRADE"` || return 1

 if [ -d stacked_xrt_observation_wt ];then
  rm -rf stacked_xrt_observation_wt/
 fi
 mkdir stacked_xrt_observation_wt
 for LEVEL2DIR in 0*_lev2 ;do
  if [ ! -d "$LEVEL2DIR" ];then
   continue
  fi
  OBSID="${LEVEL2DIR/_lev2/}"
  local SELECTION_RECORD="$LEVEL2DIR/xrt_selected_modes.tsv"
  local SELECTED_MODE SELECTED_EVENT_FILE SELECTED_EXPOSURE_MAP
  SELECTED_MODE=`autoswift_xrt_selected_mode_from_record "$SELECTION_RECORD"`
  if [ "$SELECTED_MODE" != "WT" ];then
   continue
  fi
  SELECTED_EVENT_FILE=`awk -F'\t' 'NR == 2 {print $4}' "$SELECTION_RECORD"`
  SELECTED_EXPOSURE_MAP=`awk -F'\t' 'NR == 2 {print $7}' "$SELECTION_RECORD"`
  if [ ! -f "$LEVEL2DIR/$SELECTED_EVENT_FILE" ] || [ ! -f "$LEVEL2DIR/$SELECTED_EXPOSURE_MAP" ];then
   echo "WARNING: skipping $OBSID in the WT stack because its selected event file or exposure map is missing" >> /dev/stderr
   continue
  fi
  cp -v "$LEVEL2DIR/$SELECTED_EVENT_FILE" "$LEVEL2DIR/$SELECTED_EXPOSURE_MAP" stacked_xrt_observation_wt
  STACKED_VISIT_COUNT=$((STACKED_VISIT_COUNT+1))
 done
 if [ "$STACKED_VISIT_COUNT" -eq 0 ];then
  echo "No successfully processed WT observations selected for stacking"
  rmdir stacked_xrt_observation_wt
  return 0
 fi
 TOPDIR=$PWD
 cd stacked_xrt_observation_wt
 # 
 echo "mysession" > combo.xselect
 FIRST_EVENT_FILE=`ls sw*xwtw2po_cl.evt | head -n1`
 if [ ! -s "$FIRST_EVENT_FILE" ];then
  echo "No WT event files"
  return 1
 fi
 echo "read events $FIRST_EVENT_FILE
.
yes" >> combo.xselect
 for EVENT_FILE in sw*xwtw2po_cl.evt ;do
  if [ "$EVENT_FILE" == "$FIRST_EVENT_FILE" ];then
   continue
  fi
  if [ ! -f "$EVENT_FILE" ];then
   continue
  fi
  echo "read events $EVENT_FILE" >> combo.xselect
 done
 # Just in case
 if [ -f combo.evt ];then
  rm -f combo.evt
 fi
 if [ -f combo.fit ];then
  rm -f combo.fit
 fi
 # The many white spaces are to circumvent the silly 'More?' thing!
 # The copyall=yes ensures the bad pixel extension will be written to the new file. 
 echo "

















extract events copyall=yes
save events combo.evt
yes
exit
no" >> combo.xselect
 xselect < combo.xselect
 # Check exposure time
 XRT_EXPOSURE_TIME_SEC=`listhead combo.evt | grep -m1 EXP | awk '{print $2}'`
 TEST=`echo "$XRT_EXPOSURE_TIME_SEC" "$MIN_XRT_EXPOSURE_TIME_SEC" | awk '{if ( $1 > $2 ) print 1 ;else print 0 }'`
 if [ $TEST -ne 1 ];then
  echo "The exposure time of $EVENTFILE is too short: $XRT_EXPOSURE_TIME_SEC sec < $MIN_XRT_EXPOSURE_TIME_SEC sec"
  cd $TOPDIR
  return 1
 fi
 # 
 # Prepare region file
 echo "mysession
read events combo.evt
.
yes
extract image
save image combo.fit
exit
no" | xselect
 command -v $SKY2XY &>/dev/null
 if [ $? -ne 0 ];then
  echo "ERROR: please install $SKY2XY from WCSTools" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ##################### HACK #####################
 ########### Custom extraction region for PS18kh ###########
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,52.462232,64.205216)",$4,$5}' > bck_xrt.reg 
 ########### Extraction regions from the per-directory target configuration ###########
 if [ "$TARGET_CONFIG_LOADED" = "1" ];then
  : ${XRT_STACKED_SRC_RADIUS_PIX="20"}
  # WT background annulus symmetric about 100 pix (the WT window half-width),
  # see https://www.swift.ac.uk/analysis/xrt/backscal.php and the comments below
  : ${XRT_STACKED_WT_BKG_INNER_PIX="70"}
  : ${XRT_STACKED_WT_BKG_OUTER_PIX="130"}
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk -v r="$XRT_STACKED_SRC_RADIUS_PIX" '{printf "circle(%lf,%lf,%s)",$5,$6,r}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk -v r1="$XRT_STACKED_WT_BKG_INNER_PIX" -v r2="$XRT_STACKED_WT_BKG_OUTER_PIX" '{printf "annulus(%lf,%lf,%s,%s)",$5,$6,r1,r2}' > bck_xrt.reg
 ########### Custom extraction region for ASASSN-19hl ###########
 elif [ "$OBJNAME" = "ASASSN-19hl" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,30,190)",$4,$5}' > bck_xrt.reg
 #fi
 ########### Custom extraction region for OGLE17aaj ###########
 elif [ "$OBJNAME" = "OGLE17aaj" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,30,65)",$4,$5}' > bck_xrt.reg
 #fi
 ########### Custom extraction region for ASASSN-18fv ###########
 elif [ "$OBJNAME" = "ASASSN-18fv" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,77,101)",$4,$5}' > bck_xrt.reg 
 elif [ "$OBJNAME" = "PNVJ14372177-5847400" ] ;then
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "circle(%lf,%lf,20)",$5,$6}' > src_xrt.reg
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,30,65)",$5,$6}' > bck_xrt.reg 
 #fi
 ########### Large extraction regions ###########
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,40)",$4,$5}' > src_xrt.reg
 #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,50,90)",$4,$5}' > bck_xrt.reg 
 ########### Standard extraction regions ###########
 else
  #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "circle(%lf,%lf,20)",$4,$5}' > src_xrt.reg
  #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | grep 'Output pixel coordinates' | awk '{printf "annulus(%lf,%lf,30,80)",$4,$5}' > bck_xrt.reg 
  echo $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" > test2.txt
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "circle(%lf,%lf,20)",$5,$6}' > src_xrt.reg
  #$SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,30,80)",$5,$6}' > bck_xrt.reg 
  # https://www.swift.ac.uk/analysis/xrt/backscal.php
  # It may be preferable to use an annulus, centred on the source position, for WT background regions,
  # with inner and outer radii = r_1 and r_2, chosen to be symmetrically placed about 100 pixels (the half-width 
  # of the WT window) - for example r_1 = 80, r_2 = 120, or r_1 = 70, r_2 = 130, etc - as this ensures that no matter 
  # where the source is in the WT window, the background region will contain (r_2 - r_1 - 1) pixels in 1D (minus one, 
  # as the end-of-window pixels are flagged as bad by the ground software processing and not available for use. 
  # Strictly speaking, if the source is close to the centre of the window and the annulus therefore overlaps both ends
  # of the strip, this should be minus two, while if the annulus doesn't actually enclose the end of the strip, r_2 - r_1 
  # is correct. Plus or minus one pixel makes a negligible difference, though). In this case, the background BACKSCAL 
  # should be set to (r_2 - r_1 -1), and the source to 2 r_s (assuming the source region is circular, as before.) 
  # Obviously, this is only appropriate if the source is located within the WT window and not near the bad columns. 
  $SKY2XY combo.fit "$OBJ_RA" "$OBJ_DEC" | awk '{printf "annulus(%lf,%lf,70,130)",$5,$6}' > bck_xrt.reg 
 fi
 # Manually set BACKSCAL keywords for WT mode background subtraction
 # https://www.swift.ac.uk/analysis/xrt/backscal.php
 BACKSCAL_SRC=`cat src_xrt.reg | awk -F')' '{print $1}' | awk -F',' '{printf "%lf", 2*$3}'`
 #BACKSCAL_BCK=`cat bck_xrt.reg | awk -F')' '{print $1}' | awk -F',' '{printf "%lf", 2*($4-$3)-1.0}'`
 BACKSCAL_BCK=`cat bck_xrt.reg | awk -F')' '{print $1}' | awk -F',' '{printf "%lf", ($4-$3)-1.0}'`
 ##############
 if [ ! -z "$FORCE_XRT_ANSWER_STACKED" ];then
  # autoswift_target.conf requests a fixed detection answer for the stacked image
  FORCE_XRT_ANSWER="$FORCE_XRT_ANSWER_STACKED"
 elif [ ! -z "$FORCE_XRT_ANSWER" ];then
  # Always ask about the stacked image even if the per-observation answer is forced:
  # OGLE17aaj is not visible in individual observations but is detected in the stacked XRT image!
  unset FORCE_XRT_ANSWER
 fi
##############
 # Visual check
 if [ -z "$FORCE_XRT_ANSWER" ];then
  if autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ ! -t 0 ];then
   echo "ERROR: FORCE_XRT_ANSWER_STACKED=yes|no is required for non-interactive stacking" >> /dev/stderr
   cd "$TOPDIR"
   return 1
  fi
  ds9 -scale mode minmax combo.fit -region src_xrt.reg -region bck_xrt.reg &
  while true ;do
   echo "Is the source visible? (yes/no)"
   read XRT_ANSWER
   if [ "yes" = "$XRT_ANSWER" ] || [ "y" = "$XRT_ANSWER" ] || [ "ys" = "$XRT_ANSWER" ] || [ "Yes" = "$XRT_ANSWER" ] || [ "YES" = "$XRT_ANSWER" ] ;then
    XRT_ANSWER="yes"
    break
   elif [ "no" = "$XRT_ANSWER" ] || [ "n" = "$XRT_ANSWER" ] || [ "N" = "$XRT_ANSWER" ] || [ "NO" = "$XRT_ANSWER" ] ;then
    XRT_ANSWER="no"
    break
   fi
  done
 else
  if [ "$FORCE_XRT_ANSWER" != "yes" ] && [ "$FORCE_XRT_ANSWER" != "no" ];then
   echo "ERROR: FORCE_XRT_ANSWER_STACKED must be yes or no (got '$FORCE_XRT_ANSWER')" >> /dev/stderr
   cd "$TOPDIR"
   return 1
  fi
  echo "WARNING: setting the XRT detection to '$FORCE_XRT_ANSWER'" >> /dev/stderr
  XRT_ANSWER="$FORCE_XRT_ANSWER"
 fi
 # Just in case
 if [ -f spec.pha ];then
  rm -f spec.pha
 fi
 if [ -f background.pha ];then
  rm -f background.pha
 fi
 #
 export XRT_ANSWER
 #
 # Extract combined spectrum
 echo "mysession
read events combo.evt
.
yes
filter region src_xrt.reg
filter grade $STACK_FILTER_GRADE
extract spectrum 
save spectrum spec.pha
$XSELECT_GOOD_PHA_RANGE
extract spectrum
save spectrum spec_limrange.pha
exit
no" > xselect_src.input
 xselect < xselect_src.input > xselect_src.output
 # Extract combined background spectrum
 echo "mysession
read events combo.evt
.
yes
filter region bck_xrt.reg
filter grade $STACK_FILTER_GRADE
extract spectrum 
save spectrum background.pha
$XSELECT_GOOD_PHA_RANGE
extract spectrum
save spectrum background_limrange.pha
exit
no" > xselect_bck.input
 xselect < xselect_bck.input > xselect_bck.output
 # Construct combined exposure map with ximage
 FIRST_INDIVIUAL_EXPOSURE_MAP=`ls sw*xwtw2po_ex.img | head -n1`
 echo "read $FIRST_INDIVIUAL_EXPOSURE_MAP" > combo.ximage
 for INDIVIUAL_EXPOSURE_MAP in sw*xwtw2po_ex.img ;do
  if [ "$INDIVIUAL_EXPOSURE_MAP" == "$FIRST_INDIVIUAL_EXPOSURE_MAP" ];then
   continue
  fi
  if [ ! -f "$INDIVIUAL_EXPOSURE_MAP" ];then
   continue
  fi
  echo "read $INDIVIUAL_EXPOSURE_MAP
sum_ima"
 done >> combo.ximage
 #
 if [ -f combo_ex.img ];then
  rm -f combo_ex.img
 fi
 #
 echo "save_ima
write_ima/file=\"combo_ex.img\" template=all
exit" >> combo.ximage
 ximage < combo.ximage
 #
 #
 if [ -f spec.arf ];then
  rm -f spec.arf
 fi
 #
 echo "combo_ex.img
spec.pha
yes
spec.arf
-1
-1
" > xrtmkarf.input
 xrtmkarf < xrtmkarf.input > xrtmkarf.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s spec.arf ];then
  echo "ERROR: spec.arf was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 RMFFILE=`grep '\.rmf' xrtmkarf.output | head -n1 | awk '{print $2}' FS="'"`
 BASERMFFILE=`basename "$RMFFILE"`
 echo "RMF file $BASERMFFILE"
 if ! stage_xrt_response_file "$RMFFILE" "$BASERMFFILE";then
  cd $TOPDIR ; return 1
 fi
 ### Save the countrate correction factor (to be applied to the Net count rate reported by Xspec)
 cat xrtmkarf.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf",100/$7}' > xspec_count_rate_correction_factor.txt 
 #
 if [ -f spec_limrange.arf ];then
  rm -f spec_limrange.arf
 fi
 #
 echo "combo_ex.img
spec_limrange.pha
yes
spec_limrange.arf
-1
-1
" > xrtmkarf_limrange.input
 xrtmkarf < xrtmkarf_limrange.input > xrtmkarf_limrange.output
 if [ $? -ne 0 ];then
  echo "ERROR: running xrtmkarf" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s spec_limrange.arf ];then
  echo "ERROR: spec_limrange.arf was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 cat xrtmkarf_limrange.output | grep 'ERC. OF FLUENCE WITHIN THE ROI:' | grep 'ON AVERAGE' | awk '{if ( $7 > 0 ) printf "%lf",100/$7}' > xspec_count_rate_correction_factor__limrange.txt 
 #
 #
 if [ -f background_backscal.pha ];then
  rm -f background_backscal.pha
 fi
 #
 echo "background.pha
background_backscal.pha
chkey backscal $BACKSCAL_BCK
exit
" | grppha
 if [ $? -ne 0 ];then
  echo "ERROR: background_backscal.pha was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ### Group the spectrum
 if [ -z "$GROUP_MIN_STACKED_SPECTRUM" ];then
  GROUP_MIN_STACKED_SPECTRUM=25
 fi
 #
 if [ -f grouped_spec.pha ];then
  rm -f grouped_spec.pha
 fi
 #
 echo "spec.pha
grouped_spec.pha
chkey backscal $BACKSCAL_SRC
chkey backfile background_backscal.pha
chkey ancrfile spec.arf
chkey respfile $BASERMFFILE
$GRPPHA_FLAG_BAD_CHANNELS
group min $GROUP_MIN_STACKED_SPECTRUM
exit
" > grppha_in.txt 
 grppha < grppha_in.txt > grppha_out.txt
 if [ $? -ne 0 ];then
  echo "ERROR: running grppha" >> /dev/stderr
  return 1
 fi
 if [ ! -s grouped_spec.pha ];then
  echo "ERROR: grouped_spec.pha was not created" >> /dev/stderr
  return 1
 fi
 ###
 #
 if [ -f background_limrange_backscal.pha ];then
  rm -f background_limrange_backscal.pha
 fi
 #
 echo "background_limrange.pha
background_limrange_backscal.pha
chkey backscal $BACKSCAL_BCK
$GRPPHA_FLAG_BAD_CHANNELS
exit
" | grppha
 if [ $? -ne 0 ];then
  echo "ERROR: background_limrange_backscal.pha was not created" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 ###
 #
 if [ -f grouped_spec_limrange.pha ];then
  rm -f grouped_spec_limrange.pha
 fi
 #
 echo "spec_limrange.pha
grouped_spec_limrange.pha
chkey backscal $BACKSCAL_SRC
chkey backfile background_limrange_backscal.pha
chkey ancrfile spec_limrange.arf
chkey respfile $BASERMFFILE
$GRPPHA_FLAG_BAD_CHANNELS
group min $GROUP_MIN_STACKED_SPECTRUM
exit
" > grppha_limrange_in.txt 
 grppha < grppha_limrange_in.txt > grppha_limrange_out.txt
 if [ $? -ne 0 ];then
  echo "ERROR: running grppha" >> /dev/stderr
  cd $TOPDIR ; return 1
 fi
 if [ ! -s grouped_spec_limrange.pha ];then
  echo "ERROR: grouped_spec_limrange.pha was not created" >> /dev/stderr
  return 1
 fi
 ###
 FIRSTSTACKXRTDATE=`for EVENTFILE in *_cl.evt ;do listhead $EVENTFILE | grep DATE-OBS | head -n1 | awk '{print $2}' FS="'" | awk '{print $1}' FS='T' ;done | sort | head -n1`
 LASTSTACKXRTDATE=`for EVENTFILE in *_cl.evt ;do listhead $EVENTFILE | grep DATE-OBS | head -n1 | awk '{print $2}' FS="'" | awk '{print $1}' FS='T' ;done | sort | tail -n1`
 export FIRSTSTACKXRTDATE
 export LASTSTACKXRTDATE
 ###
 cd $TOPDIR
 # Will use $OBJ_RA $OBJ_DEC and set $LAB_NH
 get_NH_from_LAB
 if [ $? -ne 0 ];then
  echo "ERROR in get_NH_from_LAB()" >> /dev/stderr
  #return 1
 fi
 ######

 ######
 # Run Xspec
 export RUN_XSPEC_PRELIMINARY=0
 run_xspec stacked_xrt_observation_wt
 if [ $? -ne 0 ];then
  echo "ERROR in run_xspec() stacked_xrt_observation_wt" >> /dev/stderr
  return 1
 fi
 unset RUN_XSPEC_PRELIMINARY
 # Report
 OBSID="stacked_xrt_observation_wt"
 export OBSID
 if ! verbal_description > stacked_xrt_observation_wt/autoswift_summary.txt;then
  echo "ERROR in verbal_description() stacked_xrt_observation_wt" >> /dev/stderr
  return 1
 fi
 cat stacked_xrt_observation_wt/autoswift_summary.txt

 return 0
}



###################
#### Main part ####
###################

export NH_LEAVE_FREE="no"

##### Load (or create) the per-directory target configuration file #####
load_target_config
if [ $? -ne 0 ];then
 if autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ ! -t 0 ];then
  echo "ERROR: $TOPDIR/autoswift_target.conf is required in non-interactive mode" >> /dev/stderr
  exit 1
 fi
 echo "No autoswift_target.conf found in $TOPDIR - scanning the observation FITS headers"
 scan_observation_headers
 if [ $? -ne 0 ];then
  echo "ERROR: cannot scan the observation headers to propose a target configuration" >> /dev/stderr
  exit 1
 fi
 propose_and_write_target_config
 load_target_config
 if [ $? -ne 0 ];then
  echo "ERROR: cannot load $TOPDIR/autoswift_target.conf" >> /dev/stderr
  exit 1
 fi
fi

# A target file is trusted Bash and may contain historical runtime keys, but
# explicit command-line controls remain authoritative.
if [ -n "$CLI_NON_INTERACTIVE" ];then AUTOSWIFT_NON_INTERACTIVE="$CLI_NON_INTERACTIVE" ;fi
if [ -n "$CLI_XRT_ONLY" ];then AUTOSWIFT_XRT_ONLY="$CLI_XRT_ONLY" ;fi
if [ -n "$CLI_OFFLINE" ];then AUTOSWIFT_OFFLINE="$CLI_OFFLINE" ;fi
if [ -n "$CLI_STACK" ];then AUTOSWIFT_STACK="$CLI_STACK" ;fi
if [ -n "$CLI_XRT_MODE" ];then AUTOSWIFT_XRT_MODE="$CLI_XRT_MODE" ;fi
if [ -n "$CLI_STRICT" ];then AUTOSWIFT_STRICT="$CLI_STRICT" ;fi
case "${AUTOSWIFT_STACK:-}" in
 ""|yes|no) ;;
 *) echo "ERROR: AUTOSWIFT_STACK must be yes or no" >> /dev/stderr ; exit 2 ;;
esac

##### Optional reference epoch for the light-curve plots (plotting purposes only) #####
ask_user_for_jd0

##### Bookkeeping: a few failed observations must not derail the run #####
NUMBER_OF_PROCESSED_OBSERVATIONS=0
NUMBER_OF_FAILED_OBSERVATIONS=0
FAILED_OBSID_LIST=""
STACKING_FAILED=0
function report_failed_observations {
 if [ $NUMBER_OF_FAILED_OBSERVATIONS -gt 0 ];then
  echo "
################################################################################
WARNING: $NUMBER_OF_FAILED_OBSERVATIONS of $NUMBER_OF_PROCESSED_OBSERVATIONS observations could not be processed and were SKIPPED:
  $FAILED_OBSID_LIST
Search the log above for 'ERROR processing observation' for the details.
All the light curves, stacked images and packed results are based on the
remaining observations only.
################################################################################" >> /dev/stderr
 fi
 return 0
}

function remove_failed_observation_bookkeeping {
 if [ -z "$1" ];then
  return 1
 fi
 local FAILED_OBSID="$1"
 local OUTPUT_TABLE TEMPORARY_TABLE
 rm -f "$TOPDIR/${FAILED_OBSID}_lev2/xrt_selected_modes.pending.tsv" \
       "$TOPDIR/${FAILED_OBSID}_lev2/xrt_selected_modes.tsv"
 for OUTPUT_TABLE in "$TOPDIR"/autoswift__xrt_*.dat;do
  if [ ! -f "$OUTPUT_TABLE" ];then
   continue
  fi
  TEMPORARY_TABLE="${OUTPUT_TABLE}.tmp.$$"
  if awk -v obsid="$FAILED_OBSID" '$NF != obsid' "$OUTPUT_TABLE" > "$TEMPORARY_TABLE";then
   mv "$TEMPORARY_TABLE" "$OUTPUT_TABLE"
  else
   rm -f "$TEMPORARY_TABLE"
   echo "WARNING: could not remove partial rows for $FAILED_OBSID from $OUTPUT_TABLE" >> /dev/stderr
  fi
 done
 OUTPUT_TABLE="$TOPDIR/autoswift__xrt_selected_modes.tsv"
 if [ -f "$OUTPUT_TABLE" ];then
  TEMPORARY_TABLE="${OUTPUT_TABLE}.tmp.$$"
  if awk -F'\t' -v obsid="$FAILED_OBSID" 'NR == 1 || $1 != obsid' \
       "$OUTPUT_TABLE" > "$TEMPORARY_TABLE";then
   mv "$TEMPORARY_TABLE" "$OUTPUT_TABLE"
  else
   rm -f "$TEMPORARY_TABLE"
   echo "WARNING: could not remove the mode row for $FAILED_OBSID" >> /dev/stderr
  fi
 fi
 return 0
}

# Cycle through the observations
for OBSID in 0* ;do
 echo $OBSID | grep --quiet '_level'
 if [ $? -eq 0 ];then
  continue
 fi
 echo $OBSID | grep --quiet '_lev'
 if [ $? -eq 0 ];then
  continue
 fi
 if [ ! -d $OBSID ] && [ ! -L $OBSID ];then
  continue
 fi
 echo "

################################### process_single_observation $OBSID ################################### 
 
 "
 process_single_observation $OBSID
 PROCESS_SINGLE_OBSERVATION_EXIT_CODE=$?
 # Make sure a failed observation cannot leave us stranded in its _lev2
 # directory - everything below relies on PWD being $TOPDIR
 cd "$TOPDIR"
 NUMBER_OF_PROCESSED_OBSERVATIONS=$((NUMBER_OF_PROCESSED_OBSERVATIONS+1))
 if [ $PROCESS_SINGLE_OBSERVATION_EXIT_CODE -eq 0 ];then
  echo "Successfully processed observation $OBSID" >> /dev/stderr
 else
  remove_failed_observation_bookkeeping "$OBSID"
  NUMBER_OF_FAILED_OBSERVATIONS=$((NUMBER_OF_FAILED_OBSERVATIONS+1))
  FAILED_OBSID_LIST="$FAILED_OBSID_LIST $OBSID"
  echo "
################################################
### ERROR processing observation $OBSID ###
################################################



" >> /dev/stderr
                                          
################################00010519014
 fi
 
done


# Report the failed observations (if any) before the stacking question
report_failed_observations

# Ask user if we actually need a stacked image?
CONSTRUCT_STACKED_XRT_IMAGE_ANSWER="no"
### Construct a stacked XRT image
NUMBER_OF_OBSERVING_EPOCHS=`ls -d 0*_lev2 | wc -l`
#if [ $NUMBER_OF_OBSERVING_EPOCHS -gt 1 ];then
if [ $NUMBER_OF_OBSERVING_EPOCHS -gt 0 ];then
 if [ -n "${AUTOSWIFT_STACK:-}" ];then
  CONSTRUCT_STACKED_XRT_IMAGE_ANSWER="$AUTOSWIFT_STACK"
 elif autoswift_flag_is_enabled "${AUTOSWIFT_NON_INTERACTIVE:-}" || [ ! -t 0 ];then
  echo "ERROR: --stack yes|no is required in non-interactive mode" >> /dev/stderr
  exit 1
 else
  while true ;do
   echo "##### Construct the stacked XRT image? (yes/no)"
   read CONSTRUCT_STACKED_XRT_IMAGE_ANSWER
   if [ "yes" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "y" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "ys" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "Yes" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "YES" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] ;then
    CONSTRUCT_STACKED_XRT_IMAGE_ANSWER="yes"
    break
   elif [ "no" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "n" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "N" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] || [ "NO" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] ;then
    CONSTRUCT_STACKED_XRT_IMAGE_ANSWER="no"
    break
   fi
  done
 fi
fi

### Construct a stacked XRT image
echo "Computing number of observing epochs"
NUMBER_OF_OBSERVING_EPOCHS=`ls -d 0*_lev2 | wc -l`
echo "found $NUMBER_OF_OBSERVING_EPOCHS epochs"
if [ $NUMBER_OF_OBSERVING_EPOCHS -gt 0 ] && [ "yes" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] ;then
 if [ -z "${SKY2XY:-}" ];then
  SKY2XY=`command -v sky2xy 2>/dev/null`
  export SKY2XY
 fi
 if [ -z "$SKY2XY" ] || [ ! -x "$SKY2XY" ];then
  echo "ERROR: stacked processing requires the WCSTools sky2xy executable; set SKY2XY in $HOME/.autoswiftrc" >> /dev/stderr
  exit 1
 fi
 
 echo "############ Creating a stacked XRT PC image ############" >> /dev/stderr
 stack_all_pc_data || STACKING_FAILED=1
 cd $TOPDIR
 
 echo "############ Creating a stacked XRT WT image ############" >> /dev/stderr
 stack_all_wt_data || STACKING_FAILED=1
 cd $TOPDIR

fi # if [ $NUMBER_OF_OBSERVING_EPOCHS -gt 0 ] && [ "yes" = "$CONSTRUCT_STACKED_XRT_IMAGE_ANSWER" ] ;then



### Save combined photometry files
if ! autoswift_flag_is_enabled "${AUTOSWIFT_XRT_ONLY:-}";then
 for SYSTEM in Vega ABmag ;do
  if [ -f autoswift__uvot_allinonefile_"$SYSTEM".txt ];then
   rm -f autoswift__uvot_allinonefile_"$SYSTEM".txt
  fi
  for LEV2RESULTSDIR in *_lev2 ;do if [ ! -s $LEV2RESULTSDIR/uvot_results_"$SYSTEM".txt ];then continue; fi ;cat $LEV2RESULTSDIR/uvot_results_"$SYSTEM".txt ;done | sort -k2 | grep 'JD' | head -n1 > autoswift__uvot_allinonefile_"$SYSTEM".txt
  for BAND in V B U UVW1 UVM2 UVW2 ;do
   for LEV2RESULTSDIR in *_lev2 ;do
    if [ ! -s $LEV2RESULTSDIR/uvot_results_"$SYSTEM".txt ];then
     continue
    fi
    cat $LEV2RESULTSDIR/uvot_results_"$SYSTEM".txt
   done | sort -k2 | grep " $BAND " | sort -k1 >> autoswift__uvot_allinonefile_"$SYSTEM".txt
  done # for BAND in V B U W1 M2 W2 ;do
 done # for SYSTEM in Vega ABmag ;do
fi

### Make lightcurve plots

# Find the date of the first Swift observation
if [ -z "$JD0" ];then
 JD0=`cat autoswift__uvot_*.dat autoswift__xrt_netcountrate.dat autoswift__xrt_netcountrate_upperlimits.dat | awk '{printf "%.0lf\n",$1}' | sort -n | head -n1`
fi
#

for SINGLE_FILTER_LIGHTCURVE_FILE in autoswift__uvot_*.dat ;do
 # Make sure the lightcurve file exists and is not empty
 if [ ! -s "$SINGLE_FILTER_LIGHTCURVE_FILE" ];then
  continue
 fi
 # Sort the lightcurve file
 cat "$SINGLE_FILTER_LIGHTCURVE_FILE" | sort -k1 > lightcurve$$.tmp
 mv lightcurve$$.tmp "$SINGLE_FILTER_LIGHTCURVE_FILE"
 #

 FILTER_NAME_FROM_FILENAME=`ls "$SINGLE_FILTER_LIGHTCURVE_FILE" | awk '{print $2}' FS='uvot_' | awk '{print $1}' FS='.'`
 ## Make the output look nice
 #FILTER_NAME_FROM_FILENAME_FIXED_LENGTH="${FILTER_NAME_FROM_FILENAME//_ABmag/}"
 #echo "$FILTER_NAME_FROM_FILENAME_FIXED_LENGTH" | grep --quiet 'UV'
 #if [ $? -ne 0 ];then
 # FILTER_NAME_FROM_FILENAME_FIXED_LENGTH="  $FILTER_NAME_FROM_FILENAME_FIXED_LENGTH "
 #fi
 #while [ ${#FILTER_NAME_FROM_FILENAME_FIXED_LENGTH} -lt 4 ];do
 # FILTER_NAME_FROM_FILENAME_FIXED_LENGTH="$FILTER_NAME_FROM_FILENAME_FIXED_LENGTH"
 #done
 
 # Do not plot lightcurves for ABmag
 # (they are the same as Vega mag, except for a zero-point offset)
 echo "$SINGLE_FILTER_LIGHTCURVE_FILE" | grep --quiet '_ABmag'
 if [ $? -eq 0 ];then
  FILTER_NAME_FROM_FILENAME="${FILTER_NAME_FROM_FILENAME//_ABmag/}"
  continue
 fi
 
 # Set the minimum number of points in the lightcurve for plotting
 NUMBER_OF_LINES_IN_LIGHTCURVE_FILE=`grep -v '>' "$SINGLE_FILTER_LIGHTCURVE_FILE" | wc -l`
 if [ $NUMBER_OF_LINES_IN_LIGHTCURVE_FILE -lt 3 ];then
  continue
 fi
 #
 #JD0=`head -n1 "$SINGLE_FILTER_LIGHTCURVE_FILE" | awk '{printf "%.0lf",$1}'`
 #
 LIGHTCURVE_GNUPLOT_FILENAME=`basename "$SINGLE_FILTER_LIGHTCURVE_FILE" .dat`.gnuplot
 LIGHTCURVE_EPS_FILENAME=`basename "$SINGLE_FILTER_LIGHTCURVE_FILE" .dat`.eps
 LIGHTCURVE_PNG_FILENAME=`basename "$SINGLE_FILTER_LIGHTCURVE_FILE" .dat`.png
 POINTCOLOR="black"
 if [ "$FILTER_NAME_FROM_FILENAME" == "V" ];then
  POINTCOLOR="dark-green"
 elif [ "$FILTER_NAME_FROM_FILENAME" == "B" ];then
  POINTCOLOR="blue"
 elif [ "$FILTER_NAME_FROM_FILENAME" == "U" ];then
  POINTCOLOR="dark-violet"
 elif [ "$FILTER_NAME_FROM_FILENAME" == "UVW1" ];then
  POINTCOLOR="magenta"
 elif [ "$FILTER_NAME_FROM_FILENAME" == "UVW2" ];then
  POINTCOLOR="brown"
 fi
 if [ -s "$SINGLE_FILTER_LIGHTCURVE_FILE" ];then
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel '$FILTER_NAME_FROM_FILENAME'
set title '$OBJNAME'
set yrange [] reverse
! grep -v '>' '$SINGLE_FILTER_LIGHTCURVE_FILE' > lightcurve_detections.dat
! grep '>' '$SINGLE_FILTER_LIGHTCURVE_FILE' | sed 's:>::g' > lightcurve_upperlimits.dat
plot 'lightcurve_detections.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR' title '', 'lightcurve_upperlimits.dat' u (\$1-$JD0):2 pt 11 ps 1.5 lc '$POINTCOLOR' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
  gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
 fi

done

# XRT lightcurve
if [ -s autoswift__xrt_netcountrate.dat ];then
 # Sort the lightcurve file
 cat autoswift__xrt_netcountrate.dat | sort -k1 > lightcurve$$.tmp
 mv lightcurve$$.tmp autoswift__xrt_netcountrate.dat
 #
 if [ -s autoswift__xrt_photonindex.dat ];then
  # Sort the lightcurve file
  cat autoswift__xrt_photonindex.dat | sort -k1 > lightcurve$$.tmp
  mv lightcurve$$.tmp autoswift__xrt_photonindex.dat
  #
  # Plot count rate only if we have also the spectral slope measurements
  NUMBER_OF_PHOTON_INDEX_MEASUREMENTS=`cat autoswift__xrt_photonindex.dat | wc -l`
  if [ $NUMBER_OF_PHOTON_INDEX_MEASUREMENTS -gt 2 ];then
   while read JD REST ;do
    grep "$JD " autoswift__xrt_netcountrate.dat
   done < autoswift__xrt_photonindex.dat > autoswift__xrt_netcountrate_with_photonindex.dat
   if [ -s autoswift__xrt_netcountrate_with_photonindex.dat ];then
    #
    #JD0=`head -n1 "$SINGLE_FILTER_LIGHTCURVE_FILE" | awk '{printf "%.0lf",$1}'`
    #
    LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_netcountrate_with_photonindex.dat .dat`.gnuplot
    LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_netcountrate_with_photonindex.dat .dat`.eps
    LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_netcountrate_with_photonindex.dat .dat`.png
    POINTCOLOR="dark-red"
    echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel 'XRT count rate [cts/s]'
set title '$OBJNAME'
plot 'autoswift__xrt_netcountrate_with_photonindex.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
    gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
    LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_netcountrate_with_photonindex.dat .dat`_logscale.gnuplot
    LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_netcountrate_with_photonindex.dat .dat`_logscale.eps
    LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_netcountrate_with_photonindex.dat .dat`_logscale.png
    POINTCOLOR="dark-red"
    echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel 'XRT count rate [cts/s]'
set title '$OBJNAME'
set logscale y
plot 'autoswift__xrt_netcountrate_with_photonindex.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
    gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
    LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_photonindex.dat .dat`.gnuplot
    LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_photonindex.dat .dat`.eps
    LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_photonindex.dat .dat`.png
    POINTCOLOR="red"
    echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel 'Photon index'
set title '$OBJNAME'
plot 'autoswift__xrt_photonindex.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
    gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"

   fi
  fi
 fi
fi
#### XRT upperlimits
if [ -s "autoswift__xrt_netcountrate.dat" ] || [ -s "autoswift__xrt_netcountrate_upperlimits.dat" ];then
 #
 if [ -s autoswift__xrt_netcountrate_upperlimits.dat ];then
  # Sort the lightcurve file
  cat autoswift__xrt_netcountrate_upperlimits.dat | sort -k1 > lightcurve$$.tmp
  mv lightcurve$$.tmp autoswift__xrt_netcountrate_upperlimits.dat
 fi
 #
 NUMBER_OF_LINES_IN_LIGHTCURVE_FILE=`cat autoswift__xrt_netcountrate_upperlimits.dat autoswift__xrt_netcountrate.dat | wc -l`
 if [ $NUMBER_OF_LINES_IN_LIGHTCURVE_FILE -ge 3 ];then
  LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits.dat .dat`.gnuplot
  LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits.dat .dat`.eps
  LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits.dat .dat`.png
  POINTCOLOR="red"
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ytics nomirror
set ylabel 'XRT count rate [cts/s]'
set format y '%4.2f'
set y2tics nomirror textcolor '#33A02C'
set y2label 'HR (1-10 keV)/(0.3-1 keV)' textcolor '#33A02C' offset -2.5
set format y2 '%4.1f'
set title '$OBJNAME'
plot \
'autoswift__xrt_netcountrate.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '#1F78B4' title '' axes x1y1, \
'autoswift__xrt_netcountrate_upperlimits.dat' u (\$1-$JD0):2 pt 11 ps 1.5 lc '#1F78B4' title '' axes x1y1, \
'autoswift__xrt_hr.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '#33A02C' title '' axes x1y2
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
  gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
 fi
fi
#
rm -f DEBUG_DAAAA DEBUG_NEET
if [ -s "autoswift__xrt_netcountrate__03_1keV.dat" ] || [ -s "autoswift__xrt_netcountrate_upperlimits__03_1keV.dat" ] || [ -s "autoswift__xrt_netcountrate__1_10keV.dat" ] || [ -s "autoswift__xrt_netcountrate_upperlimits__1_10keV.dat" ] ;then
 LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits_hardsoft.dat .dat`.gnuplot
 LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits_hardsoft.dat .dat`.eps
 LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits_hardsoft.dat .dat`.png
 POINTCOLOR_SOFT="dark-green"
 POINTCOLOR_HARD="blue"
 echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel 'XRT count rate [cts/s]'
set title '$OBJNAME'
plot \
'autoswift__xrt_netcountrate__03_1keV.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR_SOFT' title '0.3-1 keV', 'autoswift__xrt_netcountrate_upperlimits__03_1keV.dat' u (\$1-$JD0):2 pt 11 ps 1.5 lc '$POINTCOLOR_SOFT' title '', \
'autoswift__xrt_netcountrate__1_10keV.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR_HARD' title '1-10 keV', 'autoswift__xrt_netcountrate_upperlimits__1_10keV.dat' u (\$1-$JD0):2 pt 11 ps 1.5 lc '$POINTCOLOR_HARD' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
 gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
 # Same plot with logarithmic Y axis
 LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits_hardsoft.dat .dat`_logscale.gnuplot
 LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits_hardsoft.dat .dat`_logscale.eps
 LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_netcountrate_upperlimits_hardsoft.dat .dat`_logscale.png
 echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel 'XRT count rate [cts/s]'
set title '$OBJNAME'
set logscale y
plot \
'autoswift__xrt_netcountrate__03_1keV.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR_SOFT' title '0.3-1 keV', 'autoswift__xrt_netcountrate_upperlimits__03_1keV.dat' u (\$1-$JD0):2 pt 11 ps 1.5 lc '$POINTCOLOR_SOFT' title '', \
'autoswift__xrt_netcountrate__1_10keV.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR_HARD' title '1-10 keV', 'autoswift__xrt_netcountrate_upperlimits__1_10keV.dat' u (\$1-$JD0):2 pt 11 ps 1.5 lc '$POINTCOLOR_HARD' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
 gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
fi
#
if [ -s "autoswift__xrt_hr.dat" ];then
 NUMBER_OF_LINES_IN_LIGHTCURVE_FILE=`cat autoswift__xrt_hr.dat | wc -l`
 if [ $NUMBER_OF_LINES_IN_LIGHTCURVE_FILE -ge 3 ];then
  LIGHTCURVE_GNUPLOT_FILENAME=`basename autoswift__xrt_hr.dat .dat`.gnuplot
  LIGHTCURVE_EPS_FILENAME=`basename autoswift__xrt_hr.dat .dat`.eps
  LIGHTCURVE_PNG_FILENAME=`basename autoswift__xrt_hr.dat .dat`.png
  POINTCOLOR="magenta"
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output '$LIGHTCURVE_EPS_FILENAME'
set xlabel 'JD-$JD0'
set ylabel 'HR (1-10 keV)/(0.3-1 keV)'
set title '$OBJNAME'
plot 'autoswift__xrt_hr.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc '$POINTCOLOR' title ''
! convert -density 150 $LIGHTCURVE_EPS_FILENAME  -background white -alpha remove  $LIGHTCURVE_PNG_FILENAME
" > "$LIGHTCURVE_GNUPLOT_FILENAME"
  gnuplot "$LIGHTCURVE_GNUPLOT_FILENAME"
 fi
fi
#

### Make T-time plot
if [ -f autoswift_Ttime.dat ];then
 rm -f autoswift_Ttime.dat
fi
for LEV2RESULTSDIR in *_lev2 ;do
 if [ ! -s "$LEV2RESULTSDIR"/autoswift_summary.txt ];then
  continue
 fi
 grep --quiet 'FYI: with the extinction correction and Poole2008 mag2flux conversion but as a function of wavelength' "$LEV2RESULTSDIR"/autoswift_summary.txt
 if [ $? -ne 0 ];then
  continue
 fi
 TANDERR=`cat "$LEV2RESULTSDIR"/autoswift_summary.txt | grep -A1 'FYI: with the extinction correction and Poole2008 mag2flux conversion but as a function of wavelength we get' | grep '=' | awk '{printf "%.0lf %.0lf",$3,$5}'`
 if [ -z "$TANDERR" ];then
  continue
 fi
 T=`echo "$TANDERR" | awk '{printf "%lf",$1}'`
 if [ -z "$T" ];then
  continue
 fi
 TEST=`echo "$T > 100000" | bc -ql`
 if [ $TEST -eq 1 ];then
  continue
 fi
 TEST=`echo "$T < 1000" | bc -ql`
 if [ $TEST -eq 1 ];then
  continue
 fi
 TERR=`echo "$TANDERR" | awk '{printf "%lf",$2}'`
 TEST=`echo "$TERR > 10000" | bc -ql`
 if [ $TEST -eq 1 ];then
  continue
 fi
 JDT=`cat "$LEV2RESULTSDIR"/uvot_results_Vega.txt | grep -v -e '>' -e 'JD' | awk '{print $1}' | head -n1`
 if [ -z "$JDT" ];then
  continue
 fi
 echo "$JDT $TANDERR" >> autoswift_Ttime.dat
done
if [ -s autoswift_Ttime.dat ];then
 echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output 'autoswift_Ttime.eps'
set xlabel 'JD-$JD0'
set ylabel 'T [K]'
set title '$OBJNAME'
plot 'autoswift_Ttime.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc 'red' title ''
! convert -density 150 autoswift_Ttime.eps  -background white -alpha remove  autoswift_Ttime.png
" > autoswift_Ttime.gnuplot
 gnuplot autoswift_Ttime.gnuplot
fi

### Make T-time plot for UV-only filters
if [ -f autoswift_Ttime_UVonly.dat ];then
 rm -f autoswift_Ttime_UVonly.dat
fi
for LEV2RESULTSDIR in *_lev2 ;do
 if [ ! -s "$LEV2RESULTSDIR"/autoswift_summary.txt ];then
  continue
 fi
 grep --quiet 'FYI: for UV-only filters with the extinction correction and Poole2008 mag2flux conversion as a function of wavelength we get' "$LEV2RESULTSDIR"/autoswift_summary.txt
 if [ $? -ne 0 ];then
  continue
 fi
 TANDERR=`cat "$LEV2RESULTSDIR"/autoswift_summary.txt | grep -A1 'FYI: for UV-only filters with the extinction correction and Poole2008 mag2flux conversion as a function of wavelength we get' | grep '=' | awk '{printf "%.0lf %.0lf",$3,$5}'`
 if [ -z "$TANDERR" ];then
  continue
 fi
 T=`echo "$TANDERR" | awk '{printf "%lf",$1}'`
 if [ -z "$T" ];then
  continue
 fi
 TEST=`echo "$T > 100000" | bc -ql`
 if [ $TEST -eq 1 ];then
  continue
 fi
 TEST=`echo "$T < 1000" | bc -ql`
 if [ $TEST -eq 1 ];then
  continue
 fi
 TERR=`echo "$TANDERR" | awk '{printf "%lf",$2}'`
 TEST=`echo "$TERR > 10000" | bc -ql`
 if [ $TEST -eq 1 ];then
  continue
 fi
 JDT=`cat "$LEV2RESULTSDIR"/uvot_results_Vega.txt | grep -v -e '>' -e 'JD' | grep 'UV' | awk '{print $1}' | head -n1`
 if [ -z "$JDT" ];then
  continue
 fi
 echo "$JDT $TANDERR" >> autoswift_Ttime_UVonly.dat
done
if [ -s autoswift_Ttime_UVonly.dat ];then
 echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output 'autoswift_Ttime_UVonly.eps'
set xlabel 'JD-$JD0'
set ylabel 'T [K]'
set title '$OBJNAME (only UV filters used in the BB fit)'
plot 'autoswift_Ttime_UVonly.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc 'black' title ''
! convert -density 150 autoswift_Ttime_UVonly.eps  -background white -alpha remove  autoswift_Ttime_UVonly.png
" > autoswift_Ttime_UVonly.gnuplot
 gnuplot autoswift_Ttime_UVonly.gnuplot
fi

### Make T-time plot for UV-only filters applying redshift correction
if [ -f autoswift_Ttime_UVonly_redshifted.dat ];then
 rm -f autoswift_Ttime_UVonly_redshifted.dat
fi
if [ ! -z "$REDSHIFT" ];then
 for LEV2RESULTSDIR in *_lev2 ;do
  if [ ! -s "$LEV2RESULTSDIR"/autoswift_summary.txt ];then
   continue
  fi
  grep --quiet 'FYI: APPLYING z=' "$LEV2RESULTSDIR"/autoswift_summary.txt
  if [ $? -ne 0 ];then
   continue
  fi
  TANDERR=`cat "$LEV2RESULTSDIR"/autoswift_summary.txt | grep -A1 'FYI: APPLYING z=' | tail -n1 | awk '{printf "%.0lf %.0lf",$3,$5}'`
  if [ -z "$TANDERR" ];then
   continue
  fi
  T=`echo "$TANDERR" | awk '{printf "%lf",$1}'`
  if [ -z "$T" ];then
   continue
  fi
  TEST=`echo "$T > 100000" | bc -ql`
  if [ $TEST -eq 1 ];then
   continue
  fi
  TEST=`echo "$T < 1000" | bc -ql`
  if [ $TEST -eq 1 ];then
   continue
  fi
  TERR=`echo "$TANDERR" | awk '{printf "%lf",$2}'`
  TEST=`echo "$TERR > 15000" | bc -ql`
  if [ $TEST -eq 1 ];then
   continue
  fi
  JDT=`cat "$LEV2RESULTSDIR"/uvot_results_Vega.txt | grep -v -e '>' -e 'JD' | grep 'UV' | awk '{print $1}' | head -n1`
  if [ -z "$JDT" ];then
   continue
  fi
  echo "$JDT $TANDERR" >> autoswift_Ttime_UVonly_redshifted.dat
 done
 if [ -s autoswift_Ttime_UVonly_redshifted.dat ];then
  echo "set terminal postscript eps enhanced color solid 'Times' 24 linewidth 2
set output 'autoswift_Ttime_UVonly_redshifted.eps'
set xlabel 'JD-$JD0'
set ylabel 'T [K]'
set title '$OBJNAME (z=$REDSHIFT, only UV filters)'
plot 'autoswift_Ttime_UVonly_redshifted.dat' u (\$1-$JD0):2:3 w e pt 7 ps 1 lc 'black' title ''
! convert -density 150 autoswift_Ttime_UVonly_redshifted.eps  -background white -alpha remove  autoswift_Ttime_UVonly_redshifted.png
" > autoswift_Ttime_UVonly_redshifted.gnuplot
  gnuplot autoswift_Ttime_UVonly_redshifted.gnuplot
 fi
fi # if [ ! -z "$REDSHIFT" ];then

### Pack the results
if [ -d autoswift_results__"$OBJNAME" ];then
 #rm -rf autoswift_results__"$OBJNAME"
 if [ -d autoswift_results__"$OBJNAME"_autobackup ];then
  rm -rf autoswift_results__"$OBJNAME"_autobackup
 fi
 mv autoswift_results__"$OBJNAME" autoswift_results__"$OBJNAME"_autobackup
fi
mkdir autoswift_results__"$OBJNAME"

for i in autoswift__uvot_* autoswift__xrt_* autoswift_Ttime* ;do
 if [ -f "$i" ];then
  mv "$i" autoswift_results__"$OBJNAME"/
 fi
done

for i in *_lev2 ;do
 #cp $i/planck_wavelength_extinction_corrected__* autoswift_results__$OBJNAME/
 #cp $i/planck_UVonly_wavelength_extinction_corrected__* autoswift_results__$OBJNAME/
 #for j in $i/planck_UVonly_redshifted_wavelength_extinction_corrected__*  ;do
 for j in $i/planck_UVonly_redshifted_wavelength_extinction_corrected__* $i/planck_wavelength_extinction_corrected__* $i/planck_UVonly_wavelength_extinction_corrected__*  ;do
  if [ -f "$j" ];then
   #cp $i/planck_UVonly_redshifted_wavelength_extinction_corrected__* autoswift_results__$OBJNAME/
   cp -v "$j" autoswift_results__"$OBJNAME"/
  fi
 done
done

if [ -f stacked_xrt_observation/autoswift_summary.txt ];then
 cp stacked_xrt_observation/autoswift_summary.txt autoswift_results__"$OBJNAME"/stacked_xrt_observation_summary.txt
fi

if [ -f stacked_xrt_observation_wt/autoswift_summary.txt ];then
 cp stacked_xrt_observation_wt/autoswift_summary.txt autoswift_results__"$OBJNAME"/stacked_xrt_wt_observation_summary.txt
fi

# eps to pdf
cd autoswift_results__"$OBJNAME"/
for i in *.eps ;do
 if [ -f "$i" ];then
  if [ -s "$i" ];then
   epstopdf "$i"
  else
   echo "WARNING: removing an empty plot $i" >> /dev/stderr
   rm -f "$i"
  fi
 fi
done
cd `dirname $PWD`

if [ -f autoswift_results__"$OBJNAME".tar.bz2 ];then
 rm -f autoswift_results__"$OBJNAME".tar.bz2
fi
tar -cjf autoswift_results__"$OBJNAME".tar.bz2 autoswift_results__"$OBJNAME"/

# Repeat the failed-observations warning at the very end so it is not lost
# in the long processing log
report_failed_observations

if autoswift_flag_is_enabled "${AUTOSWIFT_STRICT:-}" && { [ "$NUMBER_OF_FAILED_OBSERVATIONS" -gt 0 ] || [ "$STACKING_FAILED" -ne 0 ]; };then
 echo "ERROR: strict mode failed because one or more requested analyses failed" >> /dev/stderr
 exit 1
fi
exit 0
