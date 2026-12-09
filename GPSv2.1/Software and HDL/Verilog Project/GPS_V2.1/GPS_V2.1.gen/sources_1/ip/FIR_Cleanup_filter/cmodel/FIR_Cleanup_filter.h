
//------------------------------------------------------------------------------
// (c) Copyright 2023 Advanced Micro Devices. All rights reserved.
//
// This file contains confidential and proprietary information
// of AMD, Inc. and is protected under U.S. and
// international copyright and other intellectual property
// laws.
//
// DISCLAIMER
// This disclaimer is not a license and does not grant any
// rights to the materials distributed herewith. Except as
// otherwise provided in a valid license issued to you by
// AMD, and to the maximum extent permitted by applicable
// law: (1) THESE MATERIALS ARE MADE AVAILABLE "AS IS" AND
// WITH ALL FAULTS, AND AMD HEREBY DISCLAIMS ALL WARRANTIES
// AND CONDITIONS, EXPRESS, IMPLIED, OR STATUTORY, INCLUDING
// BUT NOT LIMITED TO WARRANTIES OF MERCHANTABILITY, NON-
// INFRINGEMENT, OR FITNESS FOR ANY PARTICULAR PURPOSE; and
// (2) AMD shall not be liable (whether in contract or tort,
// including negligence, or under any other theory of
// liability) for any loss or damage of any kind or nature
// related to, arising under or in connection with these
// materials, including for any direct, or any indirect,
// special, incidental, or consequential loss or damage
// (including loss of data, profits, goodwill, or any type of
// loss or damage suffered as a result of any action brought
// by a third party) even if such damage or loss was
// reasonably foreseeable or AMD had been advised of the
// possibility of the same.
//
// CRITICAL APPLICATIONS
// AMD products are not designed or intended to be fail-
// safe, or for use in any application requiring fail-safe
// performance, such as life-support or safety devices or
// systems, Class III medical devices, nuclear facilities,
// applications related to the deployment of airbags, or any
// other applications that could lead to death, personal
// injury, or severe property or environmental damage
// (individually and collectively, "Critical
// Applications"). Customer assumes the sole risk and
// liability of any use of AMD products in Critical
// Applications, subject only to applicable laws and
// regulations governing limitations on product liability.
//
// THIS COPYRIGHT NOTICE AND DISCLAIMER MUST BE RETAINED AS
// PART OF THIS FILE AT ALL TIMES.
//------------------------------------------------------------------------------ 
//
// C Model configuration for the "FIR_Cleanup_filter" instance.
//
//------------------------------------------------------------------------------
//
// coefficients: +1.222333980538397169e-05,+3.573108699933322778e-05,-1.204913697449124714e-04,+8.009323223715540338e-05,+1.636535688646134688e-04,-4.028956789471489471e-04,+2.820081663236769323e-04,+1.994850971153827980e-04,-4.957705783011260399e-04,+1.997152025330626354e-04,+1.573464448878629529e-04,+3.403241589489283767e-04,-1.322945535368740292e-03,+8.827519482955374511e-04,+1.859022434472510157e-03,-4.359599151016569502e-03,+2.842580609420159235e-03,+2.220297359425714868e-03,-5.031357005132599397e-03,+1.822742795657900051e-03,+1.801244255190762207e-03,+3.534675166938788023e-03,-1.457827701550079569e-02,+1.021485868679001055e-02,+2.541168887223465775e-02,-6.847610205542072059e-02,+5.411009464406692920e-02,+6.729531994234896897e-02,-2.446255118060783329e-01,+2.365681478172050878e-01,+8.593894518078533107e-01,+2.365681478171970942e-01,-2.446255118060780831e-01,+6.729531994235218861e-02,+5.411009464406556224e-02,-6.847610205542106754e-02,+2.541168887223508449e-02,+1.021485868678967054e-02,-1.457827701549977394e-02,+3.534675166939007900e-03,+1.801244255189558743e-03,+1.822742795657967055e-03,-5.031357005132291484e-03,+2.220297359425497594e-03,+2.842580609420584242e-03,-4.359599151016669248e-03,+1.859022434472115941e-03,+8.827519482959563868e-04,-1.322945535368580264e-03,+3.403241589487739321e-04,+1.573464448878491022e-04,+1.997152025328444668e-04,-4.957705783011730942e-04,+1.994850971155557554e-04,+2.820081663237218724e-04,-4.028956789471750764e-04,+1.636535688645589877e-04,+8.009323223711512527e-05,-1.204913697448556863e-04,+3.573108699940967081e-05,+1.222333980535951107e-05
// chanpats: 173
// name: FIR_Cleanup_filter
// filter_type: 0
// rate_change: 0
// interp_rate: 1
// decim_rate: 1
// zero_pack_factor: 1
// coeff_padding: 1
// num_coeffs: 61
// coeff_sets: 1
// reloadable: 0
// is_halfband: 0
// quantization: 1
// coeff_width: 25
// coeff_fract_width: 24
// chan_seq: 0
// num_channels: 1
// num_paths: 2
// data_width: 15
// data_fract_width: 0
// output_rounding_mode: 1
// output_width: 1
// output_fract_width: 0
// config_method: 0

const double FIR_Cleanup_filter_coefficients[61] = {+1.222333980538397169e-05,+3.573108699933322778e-05,-1.204913697449124714e-04,+8.009323223715540338e-05,+1.636535688646134688e-04,-4.028956789471489471e-04,+2.820081663236769323e-04,+1.994850971153827980e-04,-4.957705783011260399e-04,+1.997152025330626354e-04,+1.573464448878629529e-04,+3.403241589489283767e-04,-1.322945535368740292e-03,+8.827519482955374511e-04,+1.859022434472510157e-03,-4.359599151016569502e-03,+2.842580609420159235e-03,+2.220297359425714868e-03,-5.031357005132599397e-03,+1.822742795657900051e-03,+1.801244255190762207e-03,+3.534675166938788023e-03,-1.457827701550079569e-02,+1.021485868679001055e-02,+2.541168887223465775e-02,-6.847610205542072059e-02,+5.411009464406692920e-02,+6.729531994234896897e-02,-2.446255118060783329e-01,+2.365681478172050878e-01,+8.593894518078533107e-01,+2.365681478171970942e-01,-2.446255118060780831e-01,+6.729531994235218861e-02,+5.411009464406556224e-02,-6.847610205542106754e-02,+2.541168887223508449e-02,+1.021485868678967054e-02,-1.457827701549977394e-02,+3.534675166939007900e-03,+1.801244255189558743e-03,+1.822742795657967055e-03,-5.031357005132291484e-03,+2.220297359425497594e-03,+2.842580609420584242e-03,-4.359599151016669248e-03,+1.859022434472115941e-03,+8.827519482959563868e-04,-1.322945535368580264e-03,+3.403241589487739321e-04,+1.573464448878491022e-04,+1.997152025328444668e-04,-4.957705783011730942e-04,+1.994850971155557554e-04,+2.820081663237218724e-04,-4.028956789471750764e-04,+1.636535688645589877e-04,+8.009323223711512527e-05,-1.204913697448556863e-04,+3.573108699940967081e-05,+1.222333980535951107e-05};

const xip_fir_v7_2_pattern FIR_Cleanup_filter_chanpats[1] = {P_BASIC};

static xip_fir_v7_2_config gen_FIR_Cleanup_filter_config() {
  xip_fir_v7_2_config config;
  config.name                = "FIR_Cleanup_filter";
  config.filter_type         = 0;
  config.rate_change         = XIP_FIR_INTEGER_RATE;
  config.interp_rate         = 1;
  config.decim_rate          = 1;
  config.zero_pack_factor    = 1;
  config.coeff               = &FIR_Cleanup_filter_coefficients[0];
  config.coeff_padding       = 1;
  config.num_coeffs          = 61;
  config.coeff_sets          = 1;
  config.reloadable          = 0;
  config.is_halfband         = 0;
  config.quantization        = XIP_FIR_QUANTIZED_ONLY;
  config.coeff_width         = 25;
  config.coeff_fract_width   = 24;
  config.chan_seq            = XIP_FIR_BASIC_CHAN_SEQ;
  config.num_channels        = 1;
  config.init_pattern        = FIR_Cleanup_filter_chanpats[0];
  config.num_paths           = 2;
  config.data_width          = 15;
  config.data_fract_width    = 0;
  config.output_rounding_mode= XIP_FIR_TRUNCATE_LSBS;
  config.output_width        = 1;
  config.output_fract_width  = 0,
  config.config_method       = XIP_FIR_CONFIG_SINGLE;
  return config;
}

const xip_fir_v7_2_config FIR_Cleanup_filter_config = gen_FIR_Cleanup_filter_config();

