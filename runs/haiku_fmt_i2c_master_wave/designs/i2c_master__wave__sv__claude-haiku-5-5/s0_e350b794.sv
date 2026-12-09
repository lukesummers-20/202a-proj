module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [1:0] {ST_IDLE, ST_START, ST_BYTE, ST_STOP} st_t;

  st_t          st_q;
  logic [1:0]   sub_q;
  logic [3:0]   bcnt_q;
  logic [7:0]   sh_q;
  logic [15:0]  prer_q;
  logic [15:0]  cnt_q;
  logic         ctr_en_q, ctr_ien_q;
  logic [7:0]   txr_q, rxr_q;
  logic         c_sta_q, c_sto_q, c_rd_q, c_wr_q, c_ack_q;
  logic         if_q, al_q, busy_q, tip_q, rxack_q;
  logic         prev_scl_q, prev_sda_q;

  logic         tick;
  logic         acc;
  logic         cmd_acc;
  logic         start_det, stop_det;
  logic         drive_chk;
  logic         lost;
  logic [7:0]   sr_val;
  logic [7:0]   rd_mux;

  function automatic logic bit_sda(input logic rd, input logic [3:0] b,
                                   input logic [7:0] t, input logic ack);
    logic [2:0] idx;
    idx = 3'(4'd7 - b);
    if (b < 4'd8) bit_sda = rd ? 1'b1 : t[idx];
    else          bit_sda = rd ? ack : 1'b1;
  endfunction

  always_comb begin
    tick = (cnt_q == prer_q);
  end

  always_comb begin
    acc = cyc_i & stb_i & ~ack_o;
    cmd_acc = acc & we_i & (adr_i == 3'd4) & ctr_en_q &
              (dat_i[6] | dat_i[5] | dat_i[4]) & (st_q == ST_IDLE);
  end

  always_comb begin
    start_det = prev_scl_q & scl_i & prev_sda_q & ~sda_i;
    stop_det  = prev_scl_q & scl_i & ~prev_sda_q & sda_i;
  end

  always_comb begin
    drive_chk = (!c_rd_q && (bcnt_q != 4'd8)) || (c_rd_q && (bcnt_q == 4'd8) && c_ack_q);
    lost = ((st_q == ST_BYTE) && (sub_q == 2'd1 || sub_q == 2'd2) && drive_chk &&
            sda_o && !sda_i && scl_i) ||
           (stop_det && (st_q == ST_START || st_q == ST_BYTE));
  end

  always_comb begin
    sr_val = {rxack_q, busy_q, al_q, 3'b000, tip_q, if_q};
    case (adr_i)
      3'd0:    rd_mux = prer_q[7:0];
      3'd1:    rd_mux = prer_q[15:8];
      3'd2:    rd_mux = {ctr_en_q, ctr_ien_q, 6'b000000};
      3'd3:    rd_mux = rxr_q;
      3'd4:    rd_mux = sr_val;
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = if_q & ctr_ien_q;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer_q     <= 16'hFFFF;
      cnt_q      <= '0;
      ctr_en_q   <= 1'b0;
      ctr_ien_q  <= 1'b0;
      txr_q      <= '0;
      rxr_q      <= '0;
      c_sta_q    <= 1'b0;
      c_sto_q    <= 1'b0;
      c_rd_q     <= 1'b0;
      c_wr_q     <= 1'b0;
      c_ack_q    <= 1'b0;
      if_q       <= 1'b0;
      al_q       <= 1'b0;
      busy_q     <= 1'b0;
      tip_q      <= 1'b0;
      rxack_q    <= 1'b0;
      prev_scl_q <= 1'b1;
      prev_sda_q <= 1'b1;
      ack_o      <= 1'b0;
      dat_o      <= '0;
      scl_o      <= 1'b1;
      sda_o      <= 1'b1;
      st_q       <= ST_IDLE;
      sub_q      <= '0;
      bcnt_q     <= '0;
      sh_q       <= '0;
    end else begin
      prev_scl_q <= scl_i;
      prev_sda_q <= sda_i;

      // prescaler: restart on command acceptance so the first phase lasts P cycles
      if (tick || cmd_acc) cnt_q <= '0;
      else                 cnt_q <= cnt_q + 16'd1;

      // register bus
      ack_o <= acc;
      if (acc) begin
        dat_o <= rd_mux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer_q[7:0]  <= dat_i;
            3'd1: prer_q[15:8] <= dat_i;
            3'd2: begin
              ctr_en_q  <= dat_i[7];
              ctr_ien_q <= dat_i[6];
            end
            3'd3: txr_q <= dat_i;
            3'd4: if (dat_i[0]) if_q <= 1'b0;
            default: ;
          endcase
        end
      end

      // command acceptance (only when idle)
      if (cmd_acc) begin
        c_sta_q <= dat_i[7];
        c_sto_q <= dat_i[6];
        c_rd_q  <= dat_i[5];
        c_wr_q  <= dat_i[4];
        c_ack_q <= dat_i[3];
        tip_q   <= 1'b1;
        bcnt_q  <= '0;
        sub_q   <= '0;
        if (dat_i[7]) al_q <= 1'b0;
        if (dat_i[7]) begin
          st_q  <= ST_START;
          sda_o <= 1'b1;
        end else if (dat_i[5] | dat_i[4]) begin
          st_q  <= ST_BYTE;
          scl_o <= 1'b0;
          sda_o <= bit_sda(dat_i[5], 4'd0, txr_q, dat_i[3]);
        end else begin
          st_q  <= ST_STOP;
          scl_o <= 1'b0;
          sda_o <= 1'b0;
        end
      end

      // engine
      if (lost) begin
        st_q  <= ST_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        tip_q <= 1'b0;
        al_q  <= 1'b1;
        if_q  <= 1'b1;
        sub_q <= '0;
      end else if (st_q != ST_IDLE && tick) begin
        case (st_q)
          ST_START: begin
            case (sub_q)
              2'd0: begin
                sub_q <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: if (scl_i) begin
                sub_q <= 2'd2;
                sda_o <= 1'b0;
              end
              2'd2: begin
                sub_q <= 2'd3;
                scl_o <= 1'b0;
              end
              default: begin
                if (c_rd_q | c_wr_q) begin
                  st_q   <= ST_BYTE;
                  sub_q  <= '0;
                  bcnt_q <= '0;
                  sda_o  <= bit_sda(c_rd_q, 4'd0, txr_q, c_ack_q);
                end else if (c_sto_q) begin
                  st_q  <= ST_STOP;
                  sub_q <= '0;
                  sda_o <= 1'b0;
                end else begin
                  st_q  <= ST_IDLE;
                  tip_q <= 1'b0;
                  if_q  <= 1'b1;
                  sub_q <= '0;
                end
              end
            endcase
          end

          ST_BYTE: begin
            case (sub_q)
              2'd0: begin
                sub_q <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: if (scl_i) sub_q <= 2'd2;
              2'd2: begin
                sub_q <= 2'd3;
                scl_o <= 1'b0;
                if (!c_rd_q && bcnt_q == 4'd8) rxack_q <= sda_i;
                if (c_rd_q && bcnt_q < 4'd8) begin
                  sh_q <= {sh_q[6:0], sda_i};
                  if (bcnt_q == 4'd7) rxr_q <= {sh_q[6:0], sda_i};
                end
              end
              default: begin
                sub_q <= '0;
                if (bcnt_q < 4'd8) begin
                  bcnt_q <= bcnt_q + 4'd1;
                  sda_o  <= bit_sda(c_rd_q, bcnt_q + 4'd1, txr_q, c_ack_q);
                end else if (c_sto_q) begin
                  st_q  <= ST_STOP;
                  sda_o <= 1'b0;
                end else begin
                  st_q  <= ST_IDLE;
                  tip_q <= 1'b0;
                  if_q  <= 1'b1;
                end
              end
            endcase
          end

          ST_STOP: begin
            case (sub_q)
              2'd0: begin
                sub_q <= 2'd1;
                scl_o <= 1'b1;
              end
              2'd1: if (scl_i) sub_q <= 2'd2;
              2'd2: begin
                sub_q <= 2'd3;
                sda_o <= 1'b1;
              end
              default: begin
                st_q  <= ST_IDLE;
                sub_q <= '0;
                tip_q <= 1'b0;
                if_q  <= 1'b1;
              end
            endcase
          end

          default: st_q <= ST_IDLE;
        endcase
      end

      // bus busy tracking
      if (start_det) busy_q <= 1'b1;
      else if (stop_det) busy_q <= 1'b0;
    end
  end

endmodule
