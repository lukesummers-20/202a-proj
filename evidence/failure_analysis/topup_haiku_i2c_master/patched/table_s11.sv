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

  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_WBIT  = 3'd2,
    S_RBIT  = 3'd3,
    S_ACKB  = 3'd4,
    S_STOP  = 3'd5
  } state_t;

  state_t st;
  logic [15:0] prer, pcnt;
  logic en, ien, rxack, busy, al, tip, if_flag_q, held;
  logic [7:0] txr, rxr, shreg, rd_mux;
  logic c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [1:0] ph;
  logic [3:0] bcnt;
  logic prev_scl, prev_sda;
  logic scl_v, sda_v;
  logic acc, cr_wr, cmd_ok, tick, adv;
  logic start_det, stop_det, stop_foreign, al_cond, al_event;

  assign acc        = cyc_i & stb_i & ~ack_o;
  assign cr_wr      = acc & we_i & (adr_i == 3'd4);
  assign cmd_ok     = cr_wr & en & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign tick       = (pcnt == prer);
  assign adv        = tick & ((ph != 2'd1) | scl_i);
  assign start_det  = scl_i & prev_scl & prev_sda & ~sda_i;
  assign stop_det   = scl_i & prev_scl & ~prev_sda & sda_i;
  assign stop_foreign = stop_det & (st != S_IDLE) & (st != S_STOP);
  assign al_cond    = tick & (ph == 2'd2) & scl_i & sda_v & ~sda_i &
                      ((st == S_WBIT) | ((st == S_ACKB) & c_rd));
  assign al_event   = al_cond | stop_foreign;

  assign inta_o = if_flag_q & ien;
  assign scl_o  = scl_v;
  assign sda_o  = sda_v;

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_flag_q};
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    scl_v = 1'b1;
    sda_v = 1'b1;
    case (st)
      S_IDLE: begin
        scl_v = ~held;
        sda_v = 1'b1;
      end
      S_START: begin
        case (ph)
          2'd0: begin scl_v = ~held; sda_v = 1'b1; end
          2'd1: begin scl_v = 1'b1;  sda_v = 1'b1; end
          2'd2: begin scl_v = 1'b1;  sda_v = 1'b0; end
          default: begin scl_v = 1'b0; sda_v = 1'b0; end
        endcase
      end
      S_WBIT: begin
        scl_v = (ph == 2'd1) | (ph == 2'd2);
        sda_v = shreg[7];
      end
      S_RBIT: begin
        scl_v = (ph == 2'd1) | (ph == 2'd2);
        sda_v = 1'b1;
      end
      S_ACKB: begin
        scl_v = (ph == 2'd1) | (ph == 2'd2);
        sda_v = c_rd ? c_ack : 1'b1;
      end
      S_STOP: begin
        case (ph)
          2'd0: begin scl_v = 1'b0; sda_v = 1'b0; end
          2'd1: begin scl_v = 1'b1; sda_v = 1'b0; end
          default: begin scl_v = 1'b1; sda_v = 1'b1; end
        endcase
      end
      default: begin scl_v = 1'b1; sda_v = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      pcnt    <= 16'd0;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      dat_o   <= 8'h00;
      ack_o   <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      if_flag_q     <= 1'b0;
      held    <= 1'b0;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      ph      <= 2'd0;
      bcnt    <= 4'd0;
      st      <= S_IDLE;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      pcnt     <= (tick | cmd_ok | ((ph == 2'd1) & ~scl_i)) ? 16'd0 : pcnt + 16'd1;

      if (acc) dat_o <= rd_mux;

      if (acc & we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          default: ;
        endcase
      end

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      if (cr_wr && dat_i[7]) al <= 1'b0;
      if (cr_wr && dat_i[0]) if_flag_q <= 1'b0;

      if (cmd_ok) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        shreg <= txr;
        ph    <= 2'd0;
        bcnt  <= 4'd0;
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7])
          st <= S_START;
        else if (dat_i[5] | dat_i[4])
          st <= dat_i[4] ? S_WBIT : S_RBIT;
        else
          st <= S_STOP;
      end else if (al_event) begin
        st   <= S_IDLE;
        held <= 1'b0;
        tip  <= 1'b0;
        al   <= 1'b1;
        if_flag_q  <= 1'b1;
        ph   <= 2'd0;
      end else begin
        case (st)
          S_START: begin
            if (adv) begin
              if (ph == 2'd3) begin
                held <= 1'b1;
                if (c_wr | c_rd) begin
                  st   <= c_wr ? S_WBIT : S_RBIT;
                  ph   <= 2'd0;
                  bcnt <= 4'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                  ph <= 2'd0;
                end else begin
                  st  <= S_IDLE;
                  tip <= 1'b0;
                  if_flag_q <= 1'b1;
                end
              end else begin
                ph <= ph + 2'd1;
              end
            end
          end

          S_WBIT: begin
            if (adv) begin
              if (ph == 2'd3) begin
                ph    <= 2'd0;
                shreg <= {shreg[6:0], 1'b0};
                bcnt  <= bcnt + 4'd1;
                if (bcnt == 4'd7) st <= S_ACKB;
              end else begin
                ph <= ph + 2'd1;
              end
            end
          end

          S_RBIT: begin
            if (adv) begin
              if (ph == 2'd2) begin
                shreg <= {shreg[6:0], sda_i};
                ph    <= 2'd3;
              end else if (ph == 2'd3) begin
                ph   <= 2'd0;
                bcnt <= bcnt + 4'd1;
                if (bcnt == 4'd7) st <= S_ACKB;
              end else begin
                ph <= ph + 2'd1;
              end
            end
          end

          S_ACKB: begin
            if (adv) begin
              if (ph == 2'd2) begin
                if (!c_rd) rxack <= sda_i;
                ph <= 2'd3;
              end else if (ph == 2'd3) begin
                ph <= 2'd0;
                if (c_rd) rxr <= shreg;
                if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st  <= S_IDLE;
                  tip <= 1'b0;
                  if_flag_q <= 1'b1;
                end
              end else begin
                ph <= ph + 2'd1;
              end
            end
          end

          S_STOP: begin
            if (adv) begin
              if (ph == 2'd2) begin
                st   <= S_IDLE;
                held <= 1'b0;
                tip  <= 1'b0;
                if_flag_q  <= 1'b1;
                ph   <= 2'd0;
              end else begin
                ph <= ph + 2'd1;
              end
            end
          end

          default: begin
            st <= S_IDLE;
          end
        endcase
      end
    end
  end

endmodule
