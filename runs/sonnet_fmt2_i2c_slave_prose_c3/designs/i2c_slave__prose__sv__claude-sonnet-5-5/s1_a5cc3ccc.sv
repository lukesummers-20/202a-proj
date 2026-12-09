module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE   = 3'd0,
        S_RX_ADDR = 3'd1,
        S_RX_PTR = 3'd2,
        S_RX_DATA = 3'd3,
        S_TX     = 3'd4
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [3:0] scl_h, sda_h;
    logic scl_f, sda_f, scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_h  <= 4'hF; sda_h <= 4'hF;
            scl_f  <= 1'b1; sda_f <= 1'b1;
            scl_p  <= 1'b1; sda_p <= 1'b1;
        end else begin
            scl_s1 <= scl;    scl_s2 <= scl_s1;
            sda_s1 <= sda_i;  sda_s2 <= sda_s1;
            scl_h  <= {scl_h[2:0], scl_s2};
            sda_h  <= {sda_h[2:0], sda_s2};
            if (scl_s2 && (&scl_h))        scl_f <= 1'b1;
            else if (!scl_s2 && !(|scl_h)) scl_f <= 1'b0;
            if (sda_s2 && (&sda_h))        sda_f <= 1'b1;
            else if (!sda_s2 && !(|sda_h)) sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_ev, stop_ev;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = ~sda_f & sda_p & scl_f;
    assign stop_ev  = sda_f & ~sda_p & scl_f;

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [3:0] cnt;
    logic       mack;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            ptr    <= 8'h00;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            cnt    <= 4'd0;
            mack   <= 1'b0;
        end else begin
            if (start_ev) begin
                state <= S_RX_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (state != S_IDLE) begin
                    if (cnt < 4'd8) begin
                        if (state != S_TX)
                            shreg <= {shreg[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                    end else if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                        if (state == S_TX)
                            mack <= ~sda_f;
                    end
                end
            end else if (scl_fall) begin
                case (state)
                    S_RX_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (shreg[0]) begin
                                state <= S_TX;
                                txsh  <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                            end else begin
                                state <= S_RX_PTR;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_RX_PTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= shreg;
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            state <= S_RX_DATA;
                            sda_o <= 1'b1;
                        end
                    end
                    S_RX_DATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                        end
                    end
                    S_TX: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            txsh  <= {txsh[6:0], 1'b0};
                            sda_o <= txsh[6];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (mack) begin
                                txsh  <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
